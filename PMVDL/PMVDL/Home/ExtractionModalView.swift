import SwiftUI

struct ExtractionModalView: View {
    @ObservedObject private var appState = AppStateManager.shared
    @Binding var addURLText: String
    @Binding var batchTarget: CloudTarget
    let isLoading: Bool
    let loadProgress: String
    let extractionSlots: [ExtractionSlot]
    let results: [ExtractResult]
    let retryingResultIndices: Set<Int>
    let batchQueuedCount: Int
    let isBatchSubmitting: Bool
    let batchProgressText: String
    let queueAllWhenReady: Bool
    let canRetryFailed: Bool
    let isYtDlpReady: Bool
    @Binding var selectedResultIndices: Set<Int>
    let localState: (String) -> UploadState?
    let megaState: (String) -> UploadState?
    let onAddURL: () -> Void
    let onRetryFailed: () -> Void
    let onRetry: (Int) -> Void
    let onLocal: (VideoQualityChoice) -> Void
    let onMega: (VideoQualityChoice) -> Void
    let onMultiple: (VideoQualityChoice, Set<CloudTarget>) -> Void
    let onQueue: (VideoQualityChoice, CloudTarget) -> Void
    let onDownloadSelected: () -> Void
    let onQueueSelected: () -> Void
    let onBatchDownload: () -> Void
    let onBatchQueue: () -> Void

    @FocusState private var isAddURLFocused: Bool

    private var addModel: HomeURLInputModel {
        HomeURLInputModel(rawText: addURLText)
    }

    private var canAddURL: Bool {
        addModel.readyCount == 1 && addModel.invalidLines.isEmpty && !isLoading
    }

    private var subtitle: String {
        if extractionSlots.isEmpty {
            if isLoading {
                return loadProgress.isEmpty ? "Extracting sources..." : loadProgress
            }
            return "Add a URL to extract downloadable sources."
        }
        let countText = "\(results.count) extracted URL\(results.count == 1 ? "" : "s") ready"
        guard isLoading else { return countText }
        let progressText = loadProgress.isEmpty ? "Extracting another URL..." : loadProgress
        return "\(countText) • \(progressText)"
    }

    private var displayRows: [ExtractionDisplayRow] {
        var completedIndex = 0
        return extractionSlots.map { slot in
            if let result = slot.result {
                let row = ExtractionDisplayRow(
                    id: slot.id,
                    url: slot.url,
                    title: slot.title,
                    thumbnailURL: slot.thumbnailURL,
                    resultIndex: completedIndex,
                    result: result,
                    activity: slot.activity
                )
                completedIndex += 1
                return row
            }
            return ExtractionDisplayRow(
                id: slot.id,
                url: slot.url,
                title: slot.title,
                thumbnailURL: slot.thumbnailURL,
                resultIndex: nil,
                result: nil,
                activity: slot.activity
            )
        }
    }

    private var usesLightweightResultRows: Bool {
        false
    }

    private var selectableResultIndices: Set<Int> {
        Set(results.indices.filter { results[$0].source != nil })
    }

    private var selectedCount: Int {
        selectedResultIndices.intersection(selectableResultIndices).count
    }

    private var allSelectableSelected: Bool {
        let selectable = selectableResultIndices
        return !selectable.isEmpty && selectable.isSubset(of: selectedResultIndices)
    }

    private var copyAllURLs: [String] {
        ExtractionURLSupport.allURLs(in: results)
    }

    var body: some View {
        VStack(spacing: 14) {
            addURLBar
            contentRows
            footer
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var addURLBar: some View {
        HStack(spacing: 12) {
            Text("Add URL")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 112, alignment: .leading)

            TextField("https://...", text: $addURLText)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .focused($isAddURLFocused)
                .onSubmit(addURLIfPossible)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Theme.surface0.opacity(0.48), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isAddURLFocused ? Theme.skyBlue.opacity(0.72) : Theme.borderSubtle, lineWidth: 1)
                )

            Button("Add", action: addURLIfPossible)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Theme.surfaceGlass)
                .disabled(!canAddURL)
        }
        .padding(12)
        .background(Theme.surfaceGlass.opacity(0.46), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.borderSubtle, lineWidth: 1)
        )
    }

    private var contentRows: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if extractionSlots.isEmpty {
                    emptyState
                } else {
                    ForEach(Array(displayRows.enumerated()), id: \.element.id) { rowIndex, row in
                        ExtractionRevealRow(
                            id: row.id,
                            rowIndex: rowIndex,
                            isResolved: row.result != nil,
                            tint: row.result?.error == nil ? Theme.skyBlue : Theme.error
                        ) {
                            if let result = row.result, let resultIndex = row.resultIndex {
                                ExtractionResultRow(
                                    row: ExtractionResultRowModel(
                                        id: row.id,
                                        index: resultIndex,
                                        title: row.title,
                                        thumbnailURL: row.thumbnailURL,
                                        result: result,
                                        activity: row.activity
                                    ),
                                    isRetrying: retryingResultIndices.contains(resultIndex),
                                    usesLightweightThumbnail: usesLightweightResultRows,
                                    isSelected: selectedResultIndices.contains(resultIndex),
                                    localState: localState,
                                    megaState: megaState,
                                    onToggleSelection: {
                                        if selectedResultIndices.contains(resultIndex) {
                                            selectedResultIndices.remove(resultIndex)
                                        } else {
                                            selectedResultIndices.insert(resultIndex)
                                        }
                                    },
                                    onRetry: { onRetry(resultIndex) },
                                    onLocal: onLocal,
                                    onMega: onMega,
                                    onMultiple: onMultiple,
                                    onQueue: onQueue
                                )
                            } else {
                                ExtractionLoadingRow(
                                    title: row.title,
                                    subtitle: loadingSubtitle(for: row.url),
                                    activity: row.activity
                                )
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                statusPill

                Text(subtitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if !isLoading, canRetryFailed {
                    Button {
                        onRetryFailed()
                    } label: {
                        Label("Retry Failed", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                if selectedCount > 0 {
                    batchTargetPicker
                    Button {
                        onDownloadSelected()
                    } label: {
                        Label("Download Selected (\(selectedCount))", systemImage: batchTarget.icon)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(Theme.skyBlue)
                    .disabled(isBatchSubmitting)
                    .help("Download the checked videos")

                    Button {
                        onQueueSelected()
                    } label: {
                        Label("Queue Selected", systemImage: "clock.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.warning)
                    .disabled(isBatchSubmitting)
                    .help("Queue the checked videos")

                    Button("Clear") {
                        selectedResultIndices.removeAll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if batchQueuedCount > 0 {
                    batchTargetPicker

                    Button {
                        onBatchDownload()
                    } label: {
                        if isBatchSubmitting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                            Text("Adding")
                        } else {
                            Label("Download All", systemImage: batchTarget.icon)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(Theme.skyBlue)
                    .disabled(isBatchSubmitting)
                    .help(isBatchSubmitting ? batchProgressText : batchTarget.homeBatchButtonTitle)

                    Button {
                        onBatchQueue()
                    } label: {
                        if queueAllWhenReady {
                            Label("Will Queue All", systemImage: "clock.badge.checkmark")
                        } else if isBatchSubmitting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                            Text("Queueing")
                        } else {
                            Label("Queue All", systemImage: "clock.badge.plus")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.warning)
                    .disabled(isBatchSubmitting)
                    .help(queueAllWhenReady ? "Queueing all downloads after extraction finishes" : "Queue all downloads for \(batchTarget.homeDisplayName)")
                }

                if !selectableResultIndices.isEmpty {
                    Button {
                        toggleSelectAll()
                    } label: {
                        Label(allSelectableSelected ? "Clear" : "Select All", systemImage: allSelectableSelected ? "xmark.circle" : "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(allSelectableSelected ? "Clear checked videos" : "Check every extracted video")
                }

                Button {
                    let count = ClipboardManager.copyAll(copyAllURLs)
                    if count > 0 {
                        ToastQueue.shared.success("Copied \(count) URL\(count == 1 ? "" : "s")")
                    } else {
                        ToastQueue.shared.warning("No URLs to copy")
                    }
                } label: {
                    Label("Copy All URLs", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(copyAllURLs.isEmpty)
                .help("Copy every extracted URL on its own line")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface0.opacity(0.48), in: RoundedRectangle(cornerRadius: 13))
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(Theme.borderSubtle, lineWidth: 1)
        )
    }

    private var batchTargetPicker: some View {
        Picker("Batch target", selection: $batchTarget) {
            ForEach(DestinationAvailabilityPolicy.newJobTargets, id: \.self) { target in
                Label(target.homeDisplayName, systemImage: target.icon).tag(target)
            }
        }
        .labelsHidden()
        .frame(width: 128)
    }

    private func toggleSelectAll() {
        if allSelectableSelected {
            selectedResultIndices.removeAll()
        } else {
            selectedResultIndices = selectableResultIndices
        }
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Text("yt-dlp")
                .font(.caption.weight(.semibold))
            Text(isYtDlpReady ? "OK" : "Missing")
                .font(.caption.weight(.bold))
                .foregroundStyle(isYtDlpReady ? Theme.success : Theme.warning)
        }
        .foregroundStyle(Theme.textPrimary)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.stack.badge.play")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.skyBlue)
            Text("No extracted results yet")
                .font(.headline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Add a URL above or extract from Home to review downloadable sources here.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
        .background(Theme.surface0.opacity(0.28), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.borderSubtle, lineWidth: 1)
        )
    }

    private func addURLIfPossible() {
        guard canAddURL else { return }
        onAddURL()
    }

    private func loadingSubtitle(for url: String) -> String {
        let text = loadProgress.isEmpty ? "Extracting sources..." : loadProgress
        guard let host = URL(string: url)?.host else { return text }
        return "\(text) • \(host)"
    }
}

/// Shared URL collection for extraction panes and copy-all controls.
enum ExtractionURLSupport {
    static func urls(for result: ExtractResult) -> [String] {
        guard let source = result.source else { return [result.url] }
        var urls = VideoResultPresentation.qualities(from: source).map(\.url)
        urls.append(result.url)
        return urls
    }

    static func allURLs(in results: [ExtractResult]) -> [String] {
        results.flatMap(urls(for:))
    }

    static func urls(in results: [ExtractResult], indices: Set<Int>) -> [String] {
        indices
            .filter { results.indices.contains($0) }
            .sorted()
            .flatMap { urls(for: results[$0]) }
    }
}

private struct ExtractionDisplayRow: Identifiable, Equatable {    let id: UUID
    let url: String
    let title: String
    let thumbnailURL: String?
    let resultIndex: Int?
    let result: ExtractResult?
    let activity: [String]
}

enum ExtractionRevealAnimationSupport {
    static let maxDelay: Double = 0.22
    static let rowDelayStep: Double = 0.045

    static func delay(forRowIndex index: Int, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        return min(maxDelay, Double(max(index, 0)) * rowDelayStep)
    }
}

private struct ExtractionRevealRow<Content: View>: View {
    let id: UUID
    let rowIndex: Int
    let isResolved: Bool
    let tint: Color
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.performanceProfile) private var performanceProfile
    @State private var isVisible = false
    @State private var glow = false

    private var revealDelay: Double {
        ExtractionRevealAnimationSupport.delay(forRowIndex: rowIndex, reduceMotion: reduceMotion)
    }

    private var allowsMotion: Bool {
        !reduceMotion
    }

    private var allowsGlow: Bool {
        allowsMotion && performanceProfile.allowsExpensiveEffects
    }

    private var contentAnimation: Animation? {
        guard allowsMotion else { return .easeOut(duration: 0.14).delay(revealDelay) }
        return .spring(response: 0.34, dampingFraction: 0.82).delay(revealDelay)
    }

    var body: some View {
        content()
            .id("\(id.uuidString)-\(isResolved ? "result" : "loading")")
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.985)))
            .opacity(isVisible ? 1 : (allowsMotion ? 0.76 : 1))
            .offset(y: isVisible || !allowsMotion ? 0 : 7)
            .scaleEffect(isVisible || !allowsMotion ? 1 : 0.99)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(tint.opacity(glow ? 0.5 : 0), lineWidth: 1.2)
                    .shadow(color: tint.opacity(glow ? 0.28 : 0), radius: glow ? 9 : 0)
            )
            .animation(contentAnimation, value: isResolved)
            .animation(contentAnimation, value: isVisible)
            .animation(allowsGlow ? .easeOut(duration: 0.2).delay(revealDelay) : nil, value: glow)
            .onAppear {
                reveal()
                if isResolved {
                    pulseGlow()
                }
            }
            .onChange(of: isResolved) { _, newValue in
                guard newValue else { return }
                reveal()
                pulseGlow()
            }
    }

    private func reveal() {
        guard !isVisible else { return }
        if allowsMotion {
            withAnimation(contentAnimation) {
                isVisible = true
            }
        } else {
            isVisible = true
        }
    }

    private func pulseGlow() {
        guard allowsGlow else { return }
        glow = false
        DispatchQueue.main.asyncAfter(deadline: .now() + revealDelay) {
            withAnimation(.easeOut(duration: 0.16)) {
                glow = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
                withAnimation(.easeOut(duration: 0.42)) {
                    glow = false
                }
            }
        }
    }
}

private struct ExtractionResultRowModel: Identifiable, Equatable {
    let id: UUID
    let index: Int
    let title: String
    let thumbnailURL: String?
    let result: ExtractResult
    let activity: [String]
    let presentation: VideoResultPresentation

    init(id: UUID, index: Int, title: String, thumbnailURL: String?, result: ExtractResult, activity: [String]) {
        self.id = id
        self.index = index
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.result = result
        self.activity = activity
        self.presentation = VideoResultPresentation(result: result, fallbackThumbnailURL: thumbnailURL)
    }
}

private struct ExtractionResultRow: View {
    let row: ExtractionResultRowModel
    let isRetrying: Bool
    let usesLightweightThumbnail: Bool
    let isSelected: Bool
    let localState: (String) -> UploadState?
    let megaState: (String) -> UploadState?
    let onToggleSelection: () -> Void
    let onRetry: () -> Void
    let onLocal: (VideoQualityChoice) -> Void
    let onMega: (VideoQualityChoice) -> Void
    let onMultiple: (VideoQualityChoice, Set<CloudTarget>) -> Void
    let onQueue: (VideoQualityChoice, CloudTarget) -> Void

    @State private var selectedQualityID: String?
    @State private var selectedTarget: CloudTarget = .local
    @State private var selectedDestinations: Set<CloudTarget> = []
    @State private var showsDestinationPicker = false

    private var result: ExtractResult {
        row.result
    }

    private var presentation: VideoResultPresentation {
        row.presentation
    }

    private var selectedQuality: VideoQualityChoice? {
        presentation.qualities.first { $0.id == selectedQualityID } ?? presentation.qualities.first
    }

    private var selectedState: UploadState? {
        guard let url = selectedQuality?.url else { return nil }
        switch selectedTarget {
        case .local: return localState(url)
        case .mega: return megaState(url)
        case .gdrive, .seedbox: return nil
        }
    }

    private var tint: Color {
        if result.error != nil { return Theme.error }
        if selectedState != nil { return stateColor(selectedState!) }
        return Theme.skyBlue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                if result.source != nil {
                    selectionToggle
                }

                thumbnail

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(row.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        statusBadge
                    }

                    HStack(spacing: 8) {
                        Text(presentation.siteName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)

                        if let runtime = presentation.durationLabel {
                            Label(runtime, systemImage: "clock")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    if let method = selectedQuality?.resolutionMethod ?? presentation.resolutionMethod {
                        Label("Resolved via \(method)", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.skyBlue)
                            .lineLimit(1)
                    }
                }
            }

            extractionActivity

            if result.source != nil {
                progressLine
                controls
            } else {
                failedContent
            }
        }
        .padding(14)
        .mobileCard(tint: tint.opacity(0.22), cornerRadius: 22, isElevated: true)
        .onAppear {
            if selectedQualityID == nil {
                selectedQualityID = presentation.recommendedQualityID
            }
        }
    }

    private var selectionToggle: some View {
        Button(action: onToggleSelection) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(isSelected ? Theme.skyBlue : Theme.textSecondary.opacity(0.78))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .help(isSelected ? "Uncheck this video" : "Check this video for download")
        .accessibilityLabel(isSelected ? "Uncheck video" : "Check video")
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(tint.opacity(0.15))
                .frame(width: 128, height: 86)

            if !usesLightweightThumbnail,
               let value = presentation.thumbnailURL,
               let url = URL(string: value),
               result.error == nil {
                ExtractionThumbnailImage(url: url, referer: row.result.url)
                .frame(width: 128, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                fallbackThumbnail
            }

            if result.error == nil {
                Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.52), in: Circle())
            }
        }
    }

    private var extractionActivity: some View {
        guard !row.activity.isEmpty else { return AnyView(EmptyView()) }
        return AnyView(
            VStack(alignment: .leading, spacing: 4) {
                Label("Extraction trace", systemImage: "waveform.path.ecg")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                ForEach(Array(row.activity.suffix(8).enumerated()), id: \.offset) { _, message in
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(message.localizedCaseInsensitiveContains("failed") ? Theme.error : Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface0.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
        )
    }

    private var fallbackThumbnail: some View {
        Image(systemName: result.error == nil ? "film.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(tint)
    }

    private var progressLine: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.surface0.opacity(0.58))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(0.62)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: proxy.size.width * progressValue)
                }
            }
            .frame(height: 7)

            Text(detailText)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                qualityPicker
                targetPicker
                Spacer(minLength: 8)
                multipleDestinationButton
                primaryAction
                queueAction
                copyButton
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    qualityPicker
                    targetPicker
                }
                HStack(spacing: 10) {
                    multipleDestinationButton
                    primaryAction
                    queueAction
                    copyButton
                }
            }
        }
        .padding(10)
        .background(Theme.surface0.opacity(0.28), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.borderSubtle, lineWidth: 1)
        )
    }

    private var qualityPicker: some View {
        Picker("Quality", selection: Binding(
            get: { selectedQualityID ?? presentation.recommendedQualityID ?? "" },
            set: { selectedQualityID = $0 }
        )) {
            ForEach(presentation.qualities) { quality in
                Text(quality.label).tag(quality.id)
            }
        }
        .labelsHidden()
        .frame(width: 136)
        .controlSize(.large)
    }

    private var targetPicker: some View {
        Picker("Target", selection: $selectedTarget) {
            ForEach(DestinationAvailabilityPolicy.newJobTargets, id: \.self) { target in
                Label(target.homeDisplayName, systemImage: target.icon).tag(target)
            }
        }
        .labelsHidden()
        .frame(width: 142)
        .controlSize(.large)
    }

    private var primaryAction: some View {
        Button {
            guard let quality = selectedQuality else { return }
            switch selectedTarget {
            case .local: onLocal(quality)
            case .mega: onMega(quality)
            case .gdrive, .seedbox: return
            }
        } label: {
            Label(selectedTarget.homeActionTitle, systemImage: selectedTarget.icon)
        }
        .buttonStyle(MobilePrimaryButtonStyle(tint: tint))
        .disabled(selectedQuality == nil)
    }

    private var queueAction: some View {
        Button {
            guard let quality = selectedQuality else { return }
            onQueue(quality, selectedTarget)
        } label: {
            Label("Queue", systemImage: "clock.badge.plus")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(Theme.warning)
        .disabled(selectedQuality == nil)
        .help("Add this download to the queue")
    }

    private var multipleDestinationButton: some View {
        Button {
            showsDestinationPicker = true
        } label: {
            Label("Multiple", systemImage: "square.3.layers.3d.down.right")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(selectedQuality == nil)
        .popover(isPresented: $showsDestinationPicker, arrowEdge: .bottom) {
            MultiDestinationPicker(selected: $selectedDestinations) {
                guard let quality = selectedQuality else { return }
                showsDestinationPicker = false
                onMultiple(quality, selectedDestinations)
            }
        }
        .help("Transfer to multiple destinations")
    }

    private var copyButton: some View {
        Button {
            if let url = selectedQuality?.url {
                ClipboardManager.copy(url)
            }
        } label: {
            Image(systemName: "doc.on.doc")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(selectedQuality == nil)
        .help("Copy selected source URL")
    }

    private var failedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(failureSummary)
                .font(.caption)
                .foregroundStyle(Theme.error)
                .lineLimit(4)

            if isRetrying {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Retrying...")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        onRetry()
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                }
            }
        }
    }

    private var failureSummary: String {
        row.activity.last(where: { $0.localizedCaseInsensitiveContains("Source failed") })
            ?? result.error
            ?? "Source failed • stage: page extraction • source: \(row.result.url)"
    }

    private var statusBadge: some View {
        Text(statusLabel)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.13), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(tint.opacity(0.32), lineWidth: 1)
            )
    }

    private var statusLabel: String {
        if let selectedState {
            return stateLabel(selectedState)
        }
        if result.error != nil {
            return isRetrying ? "Retrying" : "Failed"
        }
        return "Ready"
    }

    private var detailText: String {
        if let selectedState {
            switch selectedState {
            case .uploading(let message), .done(let message), .failed(let message):
                return message
            }
        }
        let site = presentation.siteName
        let quality = selectedQuality?.label ?? "Source"
        return "\(site) • \(quality) • Ready to download"
    }

    private var progressValue: CGFloat {
        guard let selectedState else { return 1 }
        switch selectedState {
        case .uploading:
            return 0.55
        case .done:
            return 1
        case .failed:
            return 0.18
        }
    }

    private func stateLabel(_ state: UploadState) -> String {
        switch state {
        case .uploading:
            return "Working"
        case .done:
            return "Done"
        case .failed:
            return "Failed"
        }
    }

    private func stateColor(_ state: UploadState) -> Color {
        switch state {
        case .uploading:
            return Theme.skyBlue
        case .done:
            return Theme.success
        case .failed:
            return Theme.error
        }
    }
}

private struct ExtractionThumbnailImage: View {
    let url: URL
    let referer: String

    @State private var image: NSImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else if didFail {
                Color.clear
            } else {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            }
        }
        .task(id: url.absoluteString) {
            if let cached = await ThumbnailCache.shared.cachedImage(forIdentity: url.absoluteString) {
                image = cached
                return
            }
            do {
                image = try await ThumbnailCache.downloadAndCacheImage(
                    fromImageURL: url.absoluteString,
                    cacheIdentity: url.absoluteString,
                    referer: referer
                )
            } catch {
                didFail = true
            }
        }
    }
}

/// Tunable constants for the subtle breathing pulse applied to pending extraction
/// skeleton rows. Kept internal (not `private`) so focused tests can assert the
/// pulse stays within a subtle range.
enum ExtractionPulse {
    /// Breathing period (seconds). Slow enough to read as a gentle breath.
    static let duration: Double = 1.9
    /// SkyBlue border opacity range while pulsing.
    static let minBorderOpacity: Double = 0.16
    static let maxBorderOpacity: Double = 0.40
    /// Faint skyBlue tint-wash opacity range inside the card.
    static let minWashOpacity: Double = 0.04
    static let maxWashOpacity: Double = 0.12
    /// Maximum brightness breathing applied to placeholder blocks (no scaling).
    static let brightness: Double = 0.06
}

struct ExtractionLoadingRow: View {
    let title: String
    let subtitle: String
    let activity: [String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.performanceProfile) private var performanceProfile
    @State private var isPresented = false
    @State private var shimmerPhase: CGFloat = -1
    @State private var sweepPhase: CGFloat = 0
    @State private var pulsePhase: Double = 0

    /// Motion-heavy effects (shimmer sweep + progress sweep + entrance offset)
    /// stay gated behind the existing policy: off under Accessibility Reduce
    /// Motion or reduced performance effects.
    private var allowsTravelingEffects: Bool {
        Self.allowsTravelingEffects(reduceMotion: reduceMotion,
                                    allowsLoadingAnimation: performanceProfile.allowsLoadingAnimation)
    }

    /// The subtle tint/border/brightness pulse always runs for pending skeleton
    /// rows so extraction still reads as active (e.g. under macOS Reduce Motion
    /// or an x86_64 reduced-effects Debug build). It is gentle enough that it is
    /// not a "motion-heavy" effect.
    private var allowsPulse: Bool {
        Self.pulseAnimated
    }

    /// Breathing interpolation in [0, 1], driven by the always-running pulse.
    private var pulseT: Double {
        pulsePhase
    }

    // MARK: Shared animation policy (exercised by ExtractionPulseTests)

    /// The pulse is always animated for pending extraction rows, regardless of
    /// Reduce Motion or performance profile.
    static let pulseAnimated: Bool = true

    /// True only when motion is allowed and the performance profile permits
    /// loading animation. Mirrors the previous `allowsAnimation` gate used for
    /// the shimmer/progress sweep and the entrance offset.
    static func allowsTravelingEffects(reduceMotion: Bool, allowsLoadingAnimation: Bool) -> Bool {
        !reduceMotion && allowsLoadingAnimation
    }

    private var borderOpacity: Double {
        ExtractionPulse.minBorderOpacity
            + (ExtractionPulse.maxBorderOpacity - ExtractionPulse.minBorderOpacity) * pulseT
    }

    private var washOpacity: Double {
        ExtractionPulse.minWashOpacity
            + (ExtractionPulse.maxWashOpacity - ExtractionPulse.minWashOpacity) * pulseT
    }

    private var tint: Color {
        Theme.skyBlue
    }

    private var staticProgress: CGFloat {
        0.55
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Theme.surface2.opacity(0.48))
                .frame(width: 110, height: 76)
                .overlay(
                    ExtractionPlaceholderShimmer(phase: shimmerPhase, isActive: allowsTravelingEffects)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Theme.skyBlue.opacity(washOpacity))
                )
                .brightness(pulseT * ExtractionPulse.brightness)
                .overlay(
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.38), in: Circle())
                )

            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.surface0.opacity(0.58))
                        if allowsTravelingEffects {
                            Capsule()
                                .fill(tint)
                                .frame(width: max(44, proxy.size.width * 0.28))
                                .offset(x: sweepOffset(in: proxy.size.width))
                                .shadow(color: tint.opacity(0.28), radius: 4)
                        } else {
                            Capsule()
                                .fill(tint)
                                .frame(width: proxy.size.width * staticProgress)
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 7)

                VStack(alignment: .leading, spacing: 3) {
                    Text(activity.last ?? subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    if activity.count > 1 {
                        Text("\(activity.count) extraction steps reported")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Spacer()

            Text("Extracting")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(tint.opacity(0.13), in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(tint.opacity(0.32), lineWidth: 1)
                )
        }
        .padding(14)
        .mobileCard(tint: Theme.skyBlue.opacity(0.18), cornerRadius: 22, isElevated: false)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.skyBlue.opacity(borderOpacity), lineWidth: 1.5)
        )
        .opacity(isPresented || reduceMotion ? 1 : 0.82)
        .offset(y: isPresented || reduceMotion ? 0 : 6)
        .onAppear {
            // The gentle pulse always runs for pending rows, even under
            // Reduce Motion or a reduced-effects (e.g. x86_64) build.
            withAnimation(.easeInOut(duration: ExtractionPulse.duration).repeatForever(autoreverses: true)) {
                pulsePhase = 1
            }
            // Entrance offset + motion-heavy effects stay disabled under
            // Reduce Motion; travel effects also require loading animation.
            guard allowsTravelingEffects else {
                isPresented = true
                return
            }
            withAnimation(.easeOut(duration: 0.18)) {
                isPresented = true
            }
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                shimmerPhase = 1
            }
            withAnimation(.linear(duration: 1.55).repeatForever(autoreverses: false)) {
                sweepPhase = 1
            }
        }
    }

    private func sweepOffset(in width: CGFloat) -> CGFloat {
        let segment = max(44, width * 0.28)
        return (width + segment) * sweepPhase - segment
    }
}

private struct ExtractionPlaceholderShimmer: View {
    let phase: CGFloat
    let isActive: Bool

    var body: some View {
        GeometryReader { proxy in
            if isActive {
                Rectangle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .white.opacity(0.05), location: 0.42),
                                .init(color: .white.opacity(0.16), location: 0.5),
                                .init(color: .white.opacity(0.05), location: 0.58),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: proxy.size.width * 1.8)
                    .offset(x: phase * proxy.size.width * 1.8)
            }
        }
        .clipped()
    }
}
