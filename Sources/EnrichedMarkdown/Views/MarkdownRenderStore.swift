import SwiftUI
import UIKit

/// A rendered document's original markdown paired with the parse options it
/// was rendered with — one value, so consumers can never pair a source with
/// the wrong options.
struct RenderedSource: Equatable {
    let markdown: String
    let options: MarkdownParsingOptions
    /// The render of `markdown` with source ranges, which Copy as Markdown reads, because the shown
    /// render has none.
    var sourceRanges: SourceRangeRender?

    static func == (lhs: RenderedSource, rhs: RenderedSource) -> Bool {
        lhs.markdown == rhs.markdown && lhs.options == rhs.options && lhs.sourceRanges === rhs.sourceRanges
    }
}

/// What a render depends on, as one value so a change to any of it
/// schedules exactly one re-render.
struct MarkdownRenderInputs: Equatable {
    var markdown: String
    var config: MarkdownStyleConfiguration
    var options: MarkdownParsingOptions = .commonMark
    var imageRequestHeaders: [String: String] = [:]
    var plugins = RenderPluginList()
    var writingDirection: MarkdownWritingDirection = .firstStrong
    var layoutDirection: LayoutDirection = .leftToRight
    var codeBlockLayout: MarkdownCodeBlockLayout = .wrapping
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

    /// The inputs of the render in flight, or nil when none is. A checkbox
    /// toggle drops that render so it cannot revert the toggle, and then
    /// schedules these inputs again, so a newer style such as the other
    /// appearance still lands.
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
        if inputs == renderedInputs, markdown == baseMarkdown {
            // Drops a render for other inputs that this one has superseded.
            coordinator.invalidate()
            pendingInputs = nil
            return
        }
        let resolved = markdown == baseMarkdown ? (currentMarkdown ?? markdown) : markdown
        if markdown != baseMarkdown {
            revealedSpoilers = []
        }
        baseMarkdown = markdown
        currentMarkdown = resolved
        let plugins = inputs.plugins.values
        // render adjusts the options itself; the source keeps the adjusted ones for copying.
        let effectiveOptions = MarkdownRenderer.effectiveParsingOptions(inputs.options, plugins: plugins)
        pendingInputs = inputs

        coordinator.scheduleRender {
            Self.render(resolved, inputs, withSourceRanges: false)
        } apply: { [weak self] result in
            guard let self else { return }
            objectWillChange.send()
            attributedText = SpoilerInteraction.revealing(in: result, ordinals: revealedSpoilers) ?? result
            source = RenderedSource(
                markdown: resolved,
                options: effectiveOptions,
                sourceRanges: sourceRangeRender(of: resolved, inputs)
            )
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
        attributedText = Self.render(inputs.markdown, inputs, withSourceRanges: false)
        source = RenderedSource(
            markdown: inputs.markdown,
            options: MarkdownRenderer.effectiveParsingOptions(inputs.options, plugins: plugins),
            sourceRanges: sourceRangeRender(of: inputs.markdown, inputs)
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

    /// Flips one task item's checked state in place: rendered text and
    /// tracked source, no re-parse. Drops any in-flight render so a stale
    /// result can't revert the toggle, then schedules its inputs again over
    /// the toggled source, so a style change it carried is not lost.
    func applyTaskListToggle(index: Int, checked: Bool, config: MarkdownStyleConfiguration) {
        guard let toggled = TaskListInteraction.togglingItem(
            in: attributedText,
            index: index,
            checked: checked,
            config: config
        ) else { return }

        coordinator.invalidate()
        objectWillChange.send()
        attributedText = toggled
        if let markdown = currentMarkdown {
            let updatedSource = TaskListInteraction.togglingSource(markdown, index: index, checked: checked)
            currentMarkdown = updatedSource
            if let options = source?.options, let inputs = renderedInputs {
                source = RenderedSource(
                    markdown: updatedSource,
                    options: options,
                    sourceRanges: sourceRangeRender(of: updatedSource, inputs)
                )
            }
        }
        if let pending = pendingInputs {
            pendingInputs = nil
            schedule(pending)
        }
    }

    func invalidate() {
        coordinator.invalidate()
        pendingInputs = nil
    }

    /// A render of `markdown` with source ranges, started off the main thread unless a render is
    /// scheduled first.
    private func sourceRangeRender(of markdown: String, _ inputs: MarkdownRenderInputs) -> SourceRangeRender {
        let render = SourceRangeRender { Self.render(markdown, inputs, withSourceRanges: true) }
        coordinator.scheduleFollowUp { render.renderIfNeeded() }
        return render
    }

    private nonisolated static func render(
        _ markdown: String,
        _ inputs: MarkdownRenderInputs,
        withSourceRanges: Bool
    ) -> NSAttributedString {
        MarkdownRenderer.render(
            markdown,
            config: inputs.config,
            options: inputs.options,
            imageRequestHeaders: inputs.imageRequestHeaders,
            plugins: inputs.plugins.values,
            writingDirection: inputs.writingDirection,
            layoutDirection: UIUserInterfaceLayoutDirection(inputs.layoutDirection),
            codeBlockLayout: inputs.codeBlockLayout,
            withSourceRanges: withSourceRanges
        )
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
