import SwiftUI
import UIKit

/// A rendered document's original markdown paired with the parse options it
/// was rendered with — one value, so consumers can never pair a source with
/// the wrong options.
struct RenderedSource: Equatable {
    let markdown: String
    let options: MarkdownParsingOptions
    /// Where each run of the rendered text came from in `markdown`.
    var sourceMap = SourceMap()
}

/// What a render depends on, as one value so a change to any of it
/// schedules exactly one re-render.
struct MarkdownRenderInputs: Equatable {
    @ComparedByUTF8 var markdown: String
    var config: MarkdownStyleConfiguration
    var options: MarkdownParsingOptions = .commonMark
    var imageRequestHeaders: [String: String] = [:]
    var imageSourceResolver = MarkdownImageSourceResolverReference()
    var plugins = RenderPluginList()
    var writingDirection: MarkdownWritingDirection = .firstStrong
    var layoutDirection: LayoutDirection = .leftToRight
    var codeBlockLayout: MarkdownCodeBlockLayout = .wrapping
}

/// A string that equals another only if their UTF-8 bytes match. Swift's `==`
/// also matches canonically equivalent strings, such as U+1FEF and a backtick,
/// which markdown parses differently.
@propertyWrapper
struct ComparedByUTF8: Equatable {
    var wrappedValue: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.wrappedValue.hasSameUTF8(as: rhs.wrappedValue)
    }
}

/// Plugins compare by type, and by value when they are `Equatable`, so
/// swapping a code highlighter for another one re-renders.
struct RenderPluginList: Equatable {
    var values: [any MarkdownRenderPlugin] = []

    static func == (lhs: RenderPluginList, rhs: RenderPluginList) -> Bool {
        lhs.values.elementsEqual(rhs.values) { lhs, rhs in
            guard type(of: lhs) == type(of: rhs) else { return false }
            guard let lhs = lhs as? any Equatable else { return true }
            return lhs.isEqual(to: rhs)
        }
    }
}

@MainActor
final class MarkdownRenderStore: ObservableObject {
    // Published by hand rather than through `@Published`, so the first render
    // can fill them while SwiftUI evaluates the view, where publishing is not
    // allowed. `source` changes together with `attributedText` so consumers
    // never pair a new source with a stale render result.
    private(set) var attributedText = NSAttributedString()
    private(set) var source: RenderedSource?

    /// The inputs `attributedText` was rendered from. A schedule for the same
    /// inputs has nothing new to show, so it skips the render. It still
    /// renders when a schedule for other markdown came in between, because
    /// that schedule already moved the tracked source on.
    private var renderedInputs: MarkdownRenderInputs?

    /// The inputs of the render in flight, or nil when none is. If they hold
    /// the markdown on screen, a checkbox toggle drops that render so it
    /// cannot revert the toggle, and then schedules these inputs again, so a
    /// newer style such as the other appearance still lands.
    private var pendingInputs: MarkdownRenderInputs?

    /// The caller's markdown as last scheduled. A schedule for the same base
    /// re-renders `currentMarkdown` instead — toggles survive style/flag
    /// re-renders — while a new base always wins.
    private var baseMarkdown: String?

    /// `baseMarkdown` plus any checkbox toggles applied since, tracked
    /// synchronously (unlike `source`, which waits for the render).
    private var currentMarkdown: String?

    /// Ordinals (see `SpoilerInteraction.spoilerRanges`) of spoilers revealed
    /// since the markdown last changed. Re-applied after a re-render of the
    /// same source (a theme change, say) so a revealed spoiler does not snap
    /// shut; a new source starts concealed.
    private var revealedSpoilers: Set<Int> = []

    let coordinator: AsyncRenderCoordinator

    init(coordinator: AsyncRenderCoordinator = AsyncRenderCoordinator()) {
        self.coordinator = coordinator
    }

    func schedule(_ inputs: MarkdownRenderInputs) {
        let markdown = inputs.markdown
        if isBlank(markdown) {
            coordinator.invalidate()
            objectWillChange.send()
            attributedText = NSAttributedString()
            source = nil
            renderedInputs = nil
            pendingInputs = nil
            baseMarkdown = nil
            currentMarkdown = nil
            revealedSpoilers = []
            return
        }
        let keepsBase = markdown.hasSameUTF8(as: baseMarkdown)
        if inputs == renderedInputs, keepsBase {
            // Drops a render for other inputs that this one has superseded.
            coordinator.invalidate()
            pendingInputs = nil
            return
        }
        let resolved = keepsBase ? (currentMarkdown ?? markdown) : markdown
        if !keepsBase {
            revealedSpoilers = []
        }
        baseMarkdown = markdown
        currentMarkdown = resolved
        let plugins = inputs.plugins.values
        // render adjusts the options itself; the source keeps the adjusted ones for copying.
        let effectiveOptions = MarkdownRenderer.effectiveParsingOptions(inputs.options, plugins: plugins)
        pendingInputs = inputs
        let shown = attributedText

        coordinator.scheduleRender {
            MarkdownRenderer.render(
                resolved,
                config: inputs.config,
                options: inputs.options,
                imageRequestHeaders: inputs.imageRequestHeaders,
                imageSourceResolver: inputs.imageSourceResolver.resolver,
                plugins: plugins,
                writingDirection: inputs.writingDirection,
                layoutDirection: UIUserInterfaceLayoutDirection(inputs.layoutDirection),
                codeBlockLayout: inputs.codeBlockLayout,
                previous: shown
            )
        } apply: { [weak self] result in
            guard let self else { return }
            objectWillChange.send()
            attributedText = SpoilerInteraction.revealing(in: result.text, ordinals: revealedSpoilers) ?? result.text
            source = RenderedSource(markdown: resolved, options: effectiveOptions, sourceMap: result.sourceMap)
            renderedInputs = inputs
            pendingInputs = nil
        }
    }

    /// Renders `inputs` on the calling thread while the store has nothing to
    /// show yet, so the view is measured at its real size in the same pass.
    ///
    /// It runs while SwiftUI evaluates the view, so it publishes nothing. The
    /// view reads the result straight after, and the schedule that follows on
    /// appear finds these inputs already rendered.
    func renderFirstFrameIfNeeded(_ inputs: MarkdownRenderInputs) {
        guard renderedInputs == nil, !isBlank(inputs.markdown) else { return }
        let plugins = inputs.plugins.values

        coordinator.invalidate()
        let rendered = MarkdownRenderer.render(
            inputs.markdown,
            config: inputs.config,
            options: inputs.options,
            imageRequestHeaders: inputs.imageRequestHeaders,
            imageSourceResolver: inputs.imageSourceResolver.resolver,
            plugins: plugins,
            writingDirection: inputs.writingDirection,
            layoutDirection: UIUserInterfaceLayoutDirection(inputs.layoutDirection),
            codeBlockLayout: inputs.codeBlockLayout
        )
        attributedText = rendered.text
        source = RenderedSource(
            markdown: inputs.markdown,
            options: MarkdownRenderer.effectiveParsingOptions(inputs.options, plugins: plugins),
            sourceMap: rendered.sourceMap
        )
        renderedInputs = inputs
        pendingInputs = nil
        baseMarkdown = inputs.markdown
        currentMarkdown = inputs.markdown
        revealedSpoilers = []
    }

    /// Shows the concealed spoiler covering `range` in place.
    func revealSpoiler(in range: NSRange) {
        guard let ordinal = SpoilerInteraction.spoilerRanges(in: attributedText)
            .firstIndex(where: { NSLocationInRange(range.location, $0) }),
            let revealed = SpoilerInteraction.revealing(in: attributedText, ordinals: [ordinal])
        else { return }
        objectWillChange.send()
        attributedText = revealed
        revealedSpoilers.insert(ordinal)
    }

    /// Sets one task item's checked state in the rendered text and its
    /// source, without a re-parse. If the caller's markdown is still the one
    /// on screen, the tapped checkbox also changes in `currentMarkdown`, which
    /// differs from the shown source only in checkbox states, so the shown
    /// offsets hold for it. A render in flight, such as a restyle, is then
    /// dropped and scheduled again, so it cannot revert the tap and its style
    /// still lands. Newer markdown from the caller renders as the caller
    /// wrote it.
    func applyTaskListToggle(index: Int, checked: Bool, config: MarkdownStyleConfiguration) {
        guard let toggled = TaskListInteraction.togglingItem(
            in: attributedText,
            index: index,
            checked: checked,
            config: config
        ) else { return }

        objectWillChange.send()
        attributedText = toggled
        guard let shown = source,
              let markdown = TaskListInteraction.settingTask(index, checked: checked, in: shown.markdown, sourceMap: shown.sourceMap)
        else { return }
        source = RenderedSource(markdown: markdown, options: shown.options, sourceMap: shown.sourceMap)
        guard let rendered = renderedInputs?.markdown, rendered.hasSameUTF8(as: baseMarkdown),
              let current = currentMarkdown,
              let updated = TaskListInteraction.settingTask(index, checked: checked, in: current, sourceMap: shown.sourceMap)
        else { return }
        currentMarkdown = updated
        if let pending = pendingInputs {
            coordinator.invalidate()
            pendingInputs = nil
            schedule(pending)
        }
    }

    func invalidate() {
        coordinator.invalidate()
        pendingInputs = nil
    }

    private func isBlank(_ markdown: String) -> Bool {
        markdown.isEmpty || markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private extension UIUserInterfaceLayoutDirection {
    init(_ layoutDirection: LayoutDirection) {
        switch layoutDirection {
        case .rightToLeft: self = .rightToLeft
        case .leftToRight: self = .leftToRight
        @unknown default: self = .leftToRight
        }
    }
}

private extension String {
    /// Whether this string has the same UTF-8 bytes as `other`, as `ComparedByUTF8` compares.
    func hasSameUTF8(as other: String?) -> Bool {
        guard let other else { return false }
        return utf8.count == other.utf8.count && utf8.elementsEqual(other.utf8)
    }
}
