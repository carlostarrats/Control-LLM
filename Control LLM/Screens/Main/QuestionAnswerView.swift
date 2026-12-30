//
//  QuestionAnswerView.swift
//  Control LLM
//
//  This session's questions, one per page. The question sits on a dithered
//  band (like a highlighted row on an old screen) with its answer below.
//
//  Paging: a long answer scrolls inside its page. Pulling past the end of the
//  page (bottom for the next question, top for the previous one) by more than
//  `flipDistance` and letting go flips; letting go sooner springs back. The
//  decision is made at the moment the finger lifts, so a fast flick that
//  overshoots never flips. Sending always moves to the newest page.
//

import SwiftUI

struct ChatPager: View {
    @ObservedObject var chat: ChatSessionViewModel
    /// No model is installed yet: the empty page says how to get one.
    var hasModel = true
    var onChooseModel: () -> Void = {}
    @EnvironmentObject var colorManager: ColorManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// +1 when moving to a newer page, -1 to an older one. Set one update
    /// before the page changes so the outgoing page leaves the right way.
    @State private var direction: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            if chat.turns.indices.contains(chat.viewing) {
                let turn = chat.turns[chat.viewing]
                ChatPageView(
                    turn: turn,
                    isLatest: chat.viewing == chat.turns.count - 1,
                    isGenerating: chat.isGenerating,
                    canGoBack: chat.viewing > 0,
                    canGoForward: chat.viewing < chat.turns.count - 1,
                    onFlip: { move(to: chat.viewing + $0) }
                )
                .id(turn.id)
                .transition(pageTransition)
            } else if !hasModel {
                NoModelView(onChooseModel: onChooseModel)
                    .padding(.top, 24)
                    .padding(.horizontal, 20)
            } else {
                Text("Ask anything.")
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.mutedColor)
                    .padding(.top, 24)
                    .padding(.horizontal, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .onChange(of: chat.turns.count) { old, new in
            if new > old { move(to: new - 1, duration: 0.2) }
        }
    }

    /// Flips take a little longer than the jump after sending, so the smear reads.
    private func move(to index: Int, duration: Double = 0.28) {
        guard index != chat.viewing, chat.turns.indices.contains(index) else { return }
        direction = index > chat.viewing ? 1 : -1
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: duration)) { chat.show(index) }
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: PageMotion(progress: 1, offset: 90 * direction, direction: direction),
                                 identity: PageMotion(progress: 0, offset: 0, direction: direction)),
            removal: .modifier(active: PageMotion(progress: 1, offset: -90 * direction, direction: direction, leaving: true),
                               identity: PageMotion(progress: 0, offset: 0, direction: direction, leaving: true))
        )
    }
}

/// One question and its answer.
struct ChatPageView: View {
    let turn: ChatSessionViewModel.Turn
    let isLatest: Bool
    let isGenerating: Bool
    let canGoBack: Bool
    let canGoForward: Bool
    let onFlip: (Int) -> Void

    @EnvironmentObject var colorManager: ColorManager
    @Environment(\.pageSmear) private var transitionSmear
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far the page is pulled past its end: positive past the bottom,
    /// negative past the top, 0 while scrolling within the page.
    @State private var pull: CGFloat = 0
    @State private var armed = false
    /// True while the page moves (dragged or coasting), so the text effects
    /// stay on until it settles instead of switching off mid-scroll.
    @State private var moving = false

    private let flipDistance: CGFloat = 70

    var body: some View {
        ScrollView {
            TouchBendLayer(smear: smear.amount, direction: smear.direction, moving: moving, enabled: !reduceMotion) {
                PageContent(turn: turn, isLatest: isLatest, isGenerating: isGenerating)
            }
        }
        .scrollBounceBehavior(.always)
        .scrollIndicators(.hidden)
        // Scrolling and flipping leave the keyboard alone: dismissing it
        // partway through a drag resized the screen mid-gesture. A tap on
        // the page hides it instead.
        .scrollDismissesKeyboard(.never)
        // The empty space below a short answer hides the keyboard too.
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
        })
        .onScrollGeometryChange(for: CGFloat.self, of: Self.pullDistance) { _, new in
            pull = new
            let ready = (new > flipDistance && canGoForward) || (new < -flipDistance && canGoBack)
            if ready && !armed { FeedbackService.shared.playHaptic(.light) }
            armed = ready
        }
        .onScrollPhaseChange { old, new in
            moving = new != .idle
            guard old == .interacting, new != .interacting else { return }
            if pull > flipDistance && canGoForward { onFlip(1) }
            else if pull < -flipDistance && canGoBack { onFlip(-1) }
        }
        .accessibilityAction(named: "Next question") { if canGoForward { onFlip(1) } }
        .accessibilityAction(named: "Previous question") { if canGoBack { onFlip(-1) } }
    }

    /// Smear from pulling past an end, or from the page flip, whichever is stronger.
    /// Pulling toward a page that doesn't exist smears only faintly.
    private var smear: (amount: CGFloat, direction: CGFloat) {
        let canFlip = pull > 0 ? canGoForward : canGoBack
        let fromPull = min(1, abs(pull) / flipDistance) * (canFlip ? 0.8 : 0.25)
        if transitionSmear.amount >= fromPull {
            return (transitionSmear.amount, transitionSmear.direction)
        }
        return (fromPull, pull > 0 ? 1 : -1)
    }

    private static func pullDistance(_ geo: ScrollGeometry) -> CGFloat {
        let y = geo.contentOffset.y
        let top = -geo.contentInsets.top
        let bottom = max(top, geo.contentSize.height + geo.contentInsets.bottom - geo.containerSize.height)
        if y < top { return y - top }
        if y > bottom { return y - bottom }
        return 0
    }
}

/// Holds the touch state for the bend, so a finger moving only redraws the
/// effect; the page's text (passed in as `content`) isn't rebuilt.
struct TouchBendLayer<Content: View>: View {
    var smear: CGFloat
    var direction: CGFloat
    var moving = false
    var enabled: Bool
    @ViewBuilder var content: Content

    @State private var touch: CGPoint = .zero
    @State private var touching = false
    @State private var bend: CGFloat = 0
    /// Keeps the effects on briefly after the finger lifts, while the bend
    /// eases back out.
    @State private var lingering = false
    @State private var lingerTask: Task<Void, Never>?
    @State private var height: CGFloat = 0

    /// The shaders draw the whole page into one offscreen image, so they only
    /// run while a finger is on the page, the page is still coasting, a flip
    /// is animating, or the bend is easing out. Otherwise each streamed word would redraw that image for
    /// nothing. Turned on at touch-down, before anything moves, so the switch
    /// doesn't show. Very long pages skip them: the image would be bigger
    /// than the GPU allows (16,384 px).
    private var effectsOn: Bool {
        enabled && height < 4_500 && (touching || lingering || moving || smear != 0)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
            .modifier(ChatTextEffects(touch: touch, bend: bend,
                                      smear: smear, direction: direction, enabled: effectsOn))
            .gesture(TouchPointGesture(onChange: touchChanged))
            .simultaneousGesture(TapGesture().onEnded {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                to: nil, from: nil, for: nil)
            })
    }

    private func touchChanged(_ point: CGPoint?) {
        if let point {
            touch = point
            if !touching {
                lingerTask?.cancel()
                touching = true
                lingering = true
                withAnimation(.easeOut(duration: 0.18)) { bend = 1 }
            }
        } else {
            touching = false
            withAnimation(.easeOut(duration: 0.45)) { bend = 0 }
            lingerTask?.cancel()
            lingerTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                if !Task.isCancelled { lingering = false }
            }
        }
    }
}

/// The question band and answer text.
struct PageContent: View {
    let turn: ChatSessionViewModel.Turn
    let isLatest: Bool
    let isGenerating: Bool

    @EnvironmentObject var colorManager: ColorManager

    private var answerColor: Color { colorManager.answerColor }
    private var mutedColor: Color { colorManager.mutedColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let file = turn.attachmentName {
                HStack(spacing: 6) {
                    DotIconView(points: DotIcons.paperclip, color: mutedColor, size: 14)
                        .frame(width: 18, height: 18)
                    Text(file)
                        .font(.custom("IBMPlexMono", size: 12))
                        .foregroundColor(mutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.bottom, -8)
                .accessibilityElement(children: .combine)
            }
            Text(turn.question)
                .font(.custom("IBMPlexMono", size: 16))
                .foregroundColor(colorManager.questionColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(DitherBand(color: colorManager.questionBandColor))
                .padding(.horizontal, -8)

            if turn.answer.isEmpty && isLatest && isGenerating && turn.errorMessage == nil {
                ThinkingIndicator(color: mutedColor, since: turn.asked)
            }

            // An error can follow a partial answer (e.g. cut off at the
            // length limit), so show both.
            if !turn.answer.isEmpty {
                Text(AnswerText.styled(turn.answer))
                    .font(.custom("IBMPlexMono", size: 16))
                    .foregroundColor(answerColor)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Spacer()
                    // Report: copies the answer so it can be pasted into the
                    // form, then opens the report page.
                    Button {
                        UIPasteboard.general.string = AnswerText.plain(turn.answer)
                        ReportPage.open()
                    } label: {
                        DotIconView(points: DotIcons.flag, color: mutedColor, size: 18)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(NSLocalizedString("Report this answer", comment: ""))
                    .accessibilityHint(NSLocalizedString("Copies the answer and opens the report page", comment: ""))

                    Button {
                        UIPasteboard.general.string = AnswerText.plain(turn.answer)
                        FeedbackService.shared.playHaptic(.light)
                    } label: {
                        DotIconView(points: DotIcons.copy, color: mutedColor, size: 18)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("Copy answer")
                }
            }

            if let err = turn.errorMessage {
                Text(err)
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(answerColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

}

/// A checkerboard of small dots: reads as a tinted band up close, like the
/// highlighted row on an old monochrome screen.
struct DitherBand: View {
    var color: Color
    var pitch: CGFloat = 2      // points between dot centers
    var opacity: Double = 0.12

    var body: some View {
        Canvas { ctx, size in
            let dot = pitch / 2
            var path = Path()
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = (row % 2 == 0) ? 0 : dot
                while x < size.width {
                    path.addRect(CGRect(x: x, y: y, width: dot, height: dot))
                    x += pitch
                }
                y += dot
                row += 1
            }
            ctx.fill(path, with: .color(color.opacity(opacity)))
        }
        .accessibilityHidden(true)
    }
}

/// Models write Markdown. Prose shows bold, italics and code spans as styling,
/// without heading marks or math delimiters. Fenced code blocks are shown
/// exactly as written. Links lose their tap action and show their address,
/// so a link in an attached file can't hide where it goes.
enum AnswerText {
    static func styled(_ text: String) -> AttributedString {
        // Reasoning models often leave blank lines before the answer.
        let trimmed = String(text.drop(while: { $0.isWhitespace }))
        var result = AttributedString()
        for (i, part) in trimmed.components(separatedBy: "```").enumerated() {
            result += i % 2 == 1 ? AttributedString(codeBlock(part)) : prose(part)
        }
        return result
    }

    static func plain(_ text: String) -> String {
        String(styled(text).characters)
    }

    /// A fenced block's text, without the language name after the fence.
    private static func codeBlock(_ part: String) -> String {
        var code = Substring(part)
        if let newline = code.firstIndex(of: "\n"), !code[..<newline].contains(" ") {
            code = code[code.index(after: newline)...]
        }
        if code.hasSuffix("\n") { code = code.dropLast() }
        return String(code)
    }

    /// Passed through as written: code spans, link-free "[](url)" (shown as
    /// the address), web addresses (any scheme, or "www.", with balanced
    /// brackets, without trailing punctuation) and email addresses.
    private static let keptAsWritten: NSRegularExpression = {
        let inner = #"(?:\([^\s<>`()]*\)|\[[^\s<>`\[\]]*\])"#
        let url = #"(?:[A-Za-z][A-Za-z0-9+.-]*://|www\.)(?:"# + inner + #"|[^\s<>`()\[\]])*(?:"# + inner + #"|[^\s<>`()\[\].,;:!?'"…—。、」』）])"#
        let pattern = #"`[^`]+`|\[\]\([^)\s]+\)|"# + url + #"|[A-Za-z0-9][\w.+-]*@[\w-]+(?:\.[\w-]+)+"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static func prose(_ part: String) -> AttributedString {
        // Heading marks first, on whole lines, so text after a code span keeps its "#".
        let part = part.replacingOccurrences(of: #"(?m)^[ \t]*#{1,6}[ \t]+"#, with: "", options: .regularExpression)
        var source = ""
        var last = part.startIndex
        for match in keptAsWritten.matches(in: part, range: NSRange(part.startIndex..., in: part)) {
            guard let range = Range(match.range, in: part) else { continue }
            source += cleaned(String(part[last..<range.lowerBound]))
            let kept = part[range]
            source += kept.hasPrefix("[](") ? kept.dropFirst(3).dropLast() : kept
            last = range.upperBound
        }
        source += cleaned(String(part[last...]))

        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        var parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)

        let links = parsed.runs.compactMap { run in run.link.map { (run.range, $0) } }
        for (range, url) in links.reversed() {
            let label = String(parsed[range].characters)
            parsed[range].link = nil
            if !shows(url, label) {
                parsed.insert(AttributedString(" (\(url.absoluteString))"), at: range.upperBound)
            }
        }
        return parsed
    }

    /// The label already is the address (an address written out in the text).
    private static func shows(_ url: URL, _ label: String) -> Bool {
        guard !label.isEmpty else { return false }
        // The parser may take punctuation after a host ("»", "—") into the address.
        if URL(string: label)?.absoluteString == url.absoluteString { return true }
        let forms = [url.absoluteString, url.absoluteString.removingPercentEncoding ?? ""]
        return [label, "http://" + label, "https://" + label, "mailto:" + label].contains { forms.contains($0) }
    }

    /// Prose before Markdown parsing: math delimiters go, and characters
    /// Markdown would swallow are escaped so they show.
    private static func cleaned(_ text: String) -> String {
        var t = withoutMathMarks(text)
        // Backslashes: in a file path ("C:\temp\*.*") each one is shown. Elsewhere
        // "\*" and "\_" are the model's own escapes; other backslashes are shown.
        t = escapedBackslashes(t)
        t = t.replacingOccurrences(of: "&", with: #"\&"#)
        t = t.replacingOccurrences(of: #"(?<!\\)_"#, with: #"\\_"#, options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<!\\)~"#, with: #"\\~"#, options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<=[\w)\]])\*(?=[\w(\[])"#, with: #"\\*"#, options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<=[A-Za-z0-9_])\["#, with: #"\\["#, options: .regularExpression)
        return t
    }

    private static let backslashWord = try! NSRegularExpression(pattern: #"\S*\\\S*"#)

    private static func escapedBackslashes(_ text: String) -> String {
        var out = ""
        var last = text.startIndex
        for match in backslashWord.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            out += text[last..<range.lowerBound]
            let word = String(text[range])
            let isPath = word.contains(":\\") || word.range(of: #"\\[A-Za-z0-9]"#, options: .regularExpression) != nil
            if isPath {
                // Every backslash and mark shows as written.
                for c in word { out += "\\*_~".contains(c) ? "\\\(c)" : String(c) }
            } else {
                out += word.replacingOccurrences(of: #"\\(?=[!-)+-/:-@\[-^`{-~])"#, with: #"\\\\"#, options: .regularExpression)
            }
            last = range.upperBound
        }
        return out + text[last...]
    }

    /// Drops math delimiters, only in matched pairs: "\( \)", "\[ \]", "$$ $$",
    /// and "$…$" around a short name ("$x$") or an equation ("$2x = 1$").
    /// Prices ("$1.10"), shell variables and other "$" stay.
    static func withoutMathMarks(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: #"\\\((.+?)\\\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\\[([\s\S]+?)\\\]"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\$\$([\s\S]+?)\$\$"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\$([A-Za-z][A-Za-z0-9]{0,2}|[^\s\d$][^$\n]*=[^$\n]*[^\s$])\$"#, with: "$1", options: .regularExpression)
        return t
    }
}

/// The empty chat before any model is downloaded (first launch, or after the
/// last one is deleted): models run on the phone, so one has to be downloaded
/// before a question can be answered.
struct NoModelView: View {
    var onChooseModel: () -> Void
    @EnvironmentObject var colorManager: ColorManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("Download a model to start.", comment: "Empty chat when no model is installed"))
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.questionColor)
                Text(NSLocalizedString("Models run on this device, so one has to be downloaded before you can ask anything.", comment: "Empty chat when no model is installed"))
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onChooseModel) {
                HStack(spacing: 8) {
                    DotIconView(points: DotIcons.terminal, color: colorManager.questionColor, size: 16)
                    Text(NSLocalizedString("Choose a model", comment: "Button that opens the Models page"))
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(colorManager.questionColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .overlay(Capsule().stroke(colorManager.questionColor.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
