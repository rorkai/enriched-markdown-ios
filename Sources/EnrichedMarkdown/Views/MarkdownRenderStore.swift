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

    /// The checkbox taps made since the render in flight started, or nil when
    /// no render is in flight. When it lands, each tap carries into its result
    /// if `TaskListInteraction.taskIndex(of:in:sourceMap:)` finds the tapped
    /// task there, so the render does not revert it.
    private var pendingTaps: [TaskListInteraction.Tap]?

    /// The caller's markdown as last scheduled. A schedule for the same base
    /// re-renders `currentMarkdown` instead — toggles survive style/flag
    /// re-renders — while a new base always wins.
    private var baseMarkdown: String?

    /// `baseMarkdown` plus the checkbox taps applied since. A tap made while
    /// this markdown renders reaches it when the render lands.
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
            pendingTaps = nil
            baseMarkdown = nil
            currentMarkdown = nil
            revealedSpoilers = []
            return
        }
        if inputs == renderedInputs, markdown == baseMarkdown {
            // Drops a render for other inputs that this one has superseded.
            coordinator.invalidate()
            pendingTaps = nil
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
        pendingTaps = pendingTaps ?? []

        coordinator.scheduleRender {
            MarkdownRenderer.render(
                resolved,
                config: inputs.config,
                options: inputs.options,
                imageRequestHeaders: inputs.imageRequestHeaders,
                plugins: plugins,
                writingDirection: inputs.writingDirection,
                layoutDirection: UIUserInterfaceLayoutDirection(inputs.layoutDirection),
                codeBlockLayout: inputs.codeBlockLayout
            )
        } apply: { [weak self] result in
            guard let self else { return }
            objectWillChange.send()
            var text = result.text
            var markdown = resolved
            for tap in pendingTaps ?? [] {
                let sourceMap = result.sourceMap
                guard let index = TaskListInteraction.taskIndex(of: tap, in: markdown, sourceMap: sourceMap),
                      let toggled = TaskListInteraction.togglingItem(in: text, index: index, checked: tap.checked, config: inputs.config),
                      let carried = TaskListInteraction.settingTask(index, checked: tap.checked, in: markdown, sourceMap: sourceMap)
                else { continue }
                if let current = currentMarkdown, TaskListInteraction.hasSameBytes(current, markdown) {
                    currentMarkdown = carried
                }
                text = toggled
                markdown = carried
            }
            attributedText = SpoilerInteraction.revealing(in: text, ordinals: revealedSpoilers) ?? text
            source = RenderedSource(markdown: markdown, options: effectiveOptions, sourceMap: result.sourceMap)
            renderedInputs = inputs
            pendingTaps = nil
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
        pendingTaps = nil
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
    /// source, without a re-parse. If a render is in flight, the tap carries
    /// into its result when it lands, as `pendingTaps` describes.
    func applyTaskListToggle(index: Int, checked: Bool, config: MarkdownStyleConfiguration) {
        guard let toggled = TaskListInteraction.togglingItem(
            in: attributedText,
            index: index,
            checked: checked,
            config: config
        ) else { return }

        objectWillChange.send()
        attributedText = toggled
        guard let shown = source else { return }
        let tap = TaskListInteraction.Tap(markdown: shown.markdown, sourceMap: shown.sourceMap, index: index, checked: checked)
        pendingTaps?.append(tap)
        guard let markdown = TaskListInteraction.settingTask(index, checked: checked, in: shown.markdown, sourceMap: shown.sourceMap)
        else { return }
        if let current = currentMarkdown, TaskListInteraction.hasSameBytes(current, shown.markdown) {
            currentMarkdown = markdown
        }
        source = RenderedSource(markdown: markdown, options: shown.options, sourceMap: shown.sourceMap)
    }

    func invalidate() {
        coordinator.invalidate()
        pendingTaps = nil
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
