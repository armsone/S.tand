import Combine
import AVFoundation
import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum CatalystSettingsWindowMetrics {
    static let targetSize = CGSize(width: 1_500, height: 1_000)
    static let minimumSize = CGSize(width: 640, height: 520)
}

struct SettingsView: View {
    private enum RadioEditorField: Hashable {
        case name
        case address
    }

    @ObservedObject private var model: StandViewModel
    @StateObject private var runtime: SettingsRuntimeState
    @ObservedObject private var store: SettingsStore
    @ObservedObject private var library: RecordingLibrary
    @ObservedObject private var weather: WeatherService
    @ObservedObject private var radio: InternetRadioPlayer
    @ObservedObject private var boyiso: BoyisoConnectivityService
    @ObservedObject private var macUpdater = MacUpdaterController.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsRecordings = false
    @State private var showsRadioBrowser = false
    @State private var editingRadioChannel: InternetRadioConfiguration?
    @State private var radioEditorVisible = false
    @State private var radioDraftName = ""
    @State private var radioDraftAddress = ""
    @State private var radioValidationMessage: String?
    @State private var pendingRadioDeletion: InternetRadioConfiguration?
    @State private var radioExportDocument: InternetRadioPresetDocument?
    @State private var showsRadioExporter = false
    @State private var showsRadioImporter = false
    @State private var radioImportPreview: InternetRadioImportPreview?
    @State private var radioImportErrorMessage: String?
    @State private var draggedHomeMusicChannelID: String?
    @State private var editingRadioSlot: Int?
    @State private var radioScrollRequest = 0
    @State private var confirmsRestore = false
    @FocusState private var focusedRadioField: RadioEditorField?

    init(model: StandViewModel) {
        _model = ObservedObject(wrappedValue: model)
        _runtime = StateObject(wrappedValue: SettingsRuntimeState(model: model))
        _store = ObservedObject(wrappedValue: model.settings)
        _library = ObservedObject(wrappedValue: model.library)
        _weather = ObservedObject(wrappedValue: model.weather)
        _radio = ObservedObject(wrappedValue: model.radio)
        _boyiso = ObservedObject(wrappedValue: model.boyiso)
    }

    private var accent: Color {
        store.value.displayTheme.accentColor
    }

    private var settingsContentMaxWidth: CGFloat? {
        #if targetEnvironment(macCatalyst)
        1_360
        #else
        nil
        #endif
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ZStack {
                    StandSettingsBackground(accent: accent)

                    ScrollViewReader { scrollProxy in
                        ScrollView {
                            LazyVStack(spacing: 14) {
                            SettingsHero(
                                isNightSessionActive: runtime.isNightSessionActive,
                                environmentDisplayMode: runtime.environmentDisplayMode,
                                modePreference: Binding(
                                    get: { store.value.modePreference },
                                    set: { model.setModePreference($0) }
                                ),
                                accent: accent
                            )

                            radioSettingsShortcut

                            if proxy.size.width >= 720 {
                                HStack(alignment: .top, spacing: 14) {
                                    LazyVStack(spacing: 14) {
                                        screenAndClockCard
                                        informationCard
                                    }
                                    .frame(maxWidth: .infinity)

                                    LazyVStack(spacing: 14) {
                                        permissionsCard
                                        detectionCard
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            } else {
                                LazyVStack(spacing: 14) {
                                    screenAndClockCard
                                    permissionsCard
                                    detectionCard
                                    informationCard
                                }
                            }

                                musicCard
                                    .id("internet-radio-settings")
                            }
                            .frame(maxWidth: settingsContentMaxWidth)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, proxy.size.width >= 720 ? 24 : 14)
                            .padding(.top, 8)
                            .padding(.bottom, max(28, proxy.safeAreaInsets.bottom + 16))
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .onChange(of: focusedRadioField) { _, field in
                            guard field != nil else { return }
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    scrollProxy.scrollTo("inline-radio-editor", anchor: .bottom)
                                }
                            }
                        }
                        .onChange(of: radioScrollRequest) { _, _ in
                            // LazyVStack이 아직 아래쪽 행을 그리지 않은 첫 스크롤은
                            // 애니메이션 없이 강제로 레이아웃을 계산시킨 뒤, 다음
                            // 실행 루프에서 실제로 눈에 보이는 애니메이션 스크롤을 한다.
                            scrollProxy.scrollTo("internet-radio-settings", anchor: .bottom)
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.28)) {
                                    scrollProxy.scrollTo("internet-radio-settings", anchor: .bottom)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button(action: pasteRadioAddress) {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .accessibilityLabel("주소 붙여넣기")

                    Button {
                        focusedRadioField = nil
                        showsRadioBrowser = true
                    } label: {
                        Image(systemName: "safari.fill")
                    }
                    .accessibilityLabel("웹에서 주소 찾기")

                    if let editingRadioChannel {
                        Button(role: .destructive) {
                            focusedRadioField = nil
                            pendingRadioDeletion = editingRadioChannel
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("채널 삭제")
                    }

                    Spacer()
                    Button("저장", action: saveInlineRadioChannel)
                        .fontWeight(.semibold)
                    Button {
                        focusedRadioField = nil
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel("키보드 닫기")
                }
            }
        }
        #if targetEnvironment(macCatalyst)
        .frame(
            minWidth: CatalystSettingsWindowMetrics.minimumSize.width,
            idealWidth: CatalystSettingsWindowMetrics.targetSize.width,
            maxWidth: .infinity,
            minHeight: CatalystSettingsWindowMetrics.minimumSize.height,
            idealHeight: CatalystSettingsWindowMetrics.targetSize.height,
            maxHeight: .infinity
        )
        #endif
        .preferredColorScheme(.dark)
        .tint(accent)
        .sheet(isPresented: $showsRecordings, onDismiss: {
            model.resumeMonitoringAfterPlayback()
        }) {
            RecordingsView(
                library: library,
                playbackDisabled: false,
                theme: store.value.displayTheme
            )
        }
        .standAdaptiveCover(isPresented: $showsRadioBrowser) {
            InternetRadioBrowserView(accent: accent)
        }
        .confirmationDialog(
            "\(pendingRadioDeletion?.displayName ?? "이 채널")을 삭제할까요?",
            isPresented: Binding(
                get: { pendingRadioDeletion != nil },
                set: { if !$0 { pendingRadioDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let channel = pendingRadioDeletion {
                Button("채널 삭제", role: .destructive) {
                    _ = model.removeInternetRadioChannel(id: channel.id)
                    if editingRadioChannel?.id == channel.id {
                        closeInlineRadioEditor()
                    }
                    pendingRadioDeletion = nil
                }
            }
            Button("취소", role: .cancel) { pendingRadioDeletion = nil }
        } message: {
            Text("삭제한 채널 주소는 되돌릴 수 없습니다.")
        }
        .confirmationDialog(
            "추천 설정으로 되돌릴까요?",
            isPresented: $confirmsRestore,
            titleVisibility: .visible
        ) {
            Button("추천 설정 복원", role: .destructive) {
                store.restoreRecommendedValues()
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("저장한 라디오 채널을 포함해 앱 설정이 처음 모습으로 돌아갑니다.")
        }
        .fileExporter(
            isPresented: $showsRadioExporter,
            document: radioExportDocument,
            contentType: .json,
            defaultFilename: InternetRadioPresetFile.defaultFilename
        ) { result in
            if case .failure = result {
                radioImportErrorMessage = "파일을 저장하지 못했습니다."
            }
        }
        .fileImporter(
            isPresented: $showsRadioImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleRadioImportResult(result.map { urls in urls[0] })
        }
        .sheet(item: $radioImportPreview) { preview in
            InternetRadioImportPreviewSheet(
                preview: preview,
                existingCount: store.value.internetRadioChannels.count,
                maximumCount: AppSettings.maximumInternetRadioChannelCount,
                accent: accent,
                onAdd: { model.addImportedInternetRadioChannels(preview.newEntries.map(\.channel)) },
                onReplace: { model.replaceInternetRadioChannels(with: preview.entries.map(\.channel)) },
                onCancel: {}
            )
        }
        .onAppear {
            library.reload()
            weather.refreshIfNeeded()
        }
        .animation(.easeInOut(duration: 0.25), value: store.value.displayTheme)
    }

    private var radioSettingsShortcut: some View {
        SettingsInlineButton(
            title: "인터넷 라디오",
            systemImage: "radio.fill",
            accent: accent
        ) {
            radioScrollRequest += 1
        }
        .accessibilityIdentifier("internet-radio-settings-shortcut")
        .accessibilityHint("설정 맨 아래의 인터넷 라디오 입력과 순서 편집으로 이동합니다")
    }

    private var screenAndClockCard: some View {
        StandSettingsCard(
            title: "화면과 시계",
            subtitle: "테마와 시계 글꼴을 바꿉니다",
            systemImage: "clock.fill",
            accent: accent
        ) {
            VStack(alignment: .leading, spacing: 3) {
                SettingsFieldLabel("테마")
                Text("시계를 더블 터치하면 테마가 바뀝니다.")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.48))
            }
            ThemePalettePicker(
                selection: Binding(
                    get: { store.value.displayTheme },
                    set: { store.value.displayTheme = $0 }
                )
            )

            NavigationLink {
                ClockFontSelectionView(store: store, forLandscapeDigitsOnly: false, accent: accent)
            } label: {
                SettingsNavigationRow(
                    title: "시계 글꼴",
                    value: store.value.clockFont.displayName,
                    systemImage: "textformat",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                ClockFontSelectionView(store: store, forLandscapeDigitsOnly: true, accent: accent)
            } label: {
                SettingsNavigationRow(
                    title: "플립 시계 숫자 글꼴 (가로)",
                    value: store.value.flipDigitFont.displayName,
                    systemImage: "textformat.123",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            SettingsHelpText(
                "홈 화면을 길게 누르면 시계와 날씨 같은 정보 패널을 편집할 수 있습니다."
            )
        }
    }

    private var permissionsCard: some View {
        StandSettingsCard(
            title: "권한 설정",
            subtitle: "필요한 기능만 선택해서 사용합니다",
            systemImage: "checkmark.shield.fill",
            accent: accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsFieldLabel("백그라운드 모드")
                Picker(
                    "백그라운드 모드",
                    selection: $store.value.backgroundModeEnabled
                ) {
                    Text("꺼짐").tag(false)
                    Text("켜짐").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)

                SettingsHelpText(
                    store.value.backgroundModeEnabled
                        ? "기본값입니다. 화면을 잠가도 매이트 모드의 소리·움직임 감시를 밤새 유지합니다."
                        : "앱을 벗어나면 마이크·움직임 감시를 멈춥니다. 밤새 감시하려면 켜짐을 권장합니다."
                )
            }

            SettingsToggleRow(
                title: "플래시 사용",
                subtitle: store.value.torchEnabled
                    ? "일반 알림 10% · 강한 알림은 어두움 확인 후 최대"
                    : "사용하지 않음",
                systemImage: "flashlight.on.fill",
                isOn: $store.value.torchEnabled,
                accent: accent
            )

            SettingsToggleRow(
                title: "카메라 사용",
                subtitle: cameraAmbientStatusText,
                systemImage: runtime.ambientCameraState == .measuring
                    ? "camera.metering.center.weighted"
                    : "camera.fill",
                isOn: Binding(
                    get: {
                        store.value.cameraAmbientSensingEnabled
                            && runtime.ambientCameraState != .denied
                    },
                    set: { setCameraPermissionEnabled($0) }
                ),
                accent: accent
            )

            SettingsToggleRow(
                title: "마이크 사용",
                subtitle: microphonePermissionText,
                systemImage: "mic.fill",
                isOn: Binding(
                    get: {
                        store.value.soundSensingEnabled
                            && runtime.microphoneAccess != .denied
                    },
                    set: { setMicrophonePermissionEnabled($0) }
                ),
                accent: accent
            )

            SettingsToggleRow(
                title: "위치 정보 사용",
                subtitle: locationPermissionText,
                systemImage: "location.fill",
                isOn: Binding(
                    get: {
                        store.value.weatherLocationEnabled
                            && weather.availability != .locationDenied
                    },
                    set: { setLocationPermissionEnabled($0) }
                ),
                accent: accent
            )
        }
    }

    private var detectionCard: some View {
        StandSettingsCard(
            title: "잠꼬대와 코골이",
            subtitle: "매이트 모드에서만 작동합니다",
            systemImage: "moon.zzz.fill",
            accent: accent
        ) {
            SettingsAudioStatusView(
                audio: model.audio,
                isNightSessionActive: runtime.isNightSessionActive,
                environmentDisplayMode: runtime.environmentDisplayMode,
                accent: accent
            ) {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
            }

            SettingsToggleRow(
                title: "다시 밝혀주기",
                subtitle: "박수, 핑거스냅, 뒤척임과 기기 움직임에 반응",
                systemImage: "ear.badge.waveform",
                isOn: $store.value.multiStimulusWakeEnabled,
                accent: accent
            )

            SettingsToggleRow(
                title: "코골이·잠꼬대 저장",
                subtitle: "후보 소리가 날 때 필요한 구간만 저장",
                systemImage: "record.circle",
                isOn: $store.value.recordingEnabled,
                accent: accent
            )

            SettingsInlineButton(
                title: library.clips.isEmpty ? "잠소리 열기" : "잠소리 \(library.clips.count)개 보기",
                systemImage: "play.circle.fill",
                accent: accent
            ) {
                model.pauseMonitoringForPlayback()
                showsRecordings = true
            }

            SettingsHelpText(
                "처음 1분 동안 방의 평소 소리를 익힙니다. 이후 평균보다 커진 순간에는 바로 화들짝 반응하고, 녹음은 이 기기 안에서만 처리합니다."
            )
        }
    }

    private var boyisoCard: some View {
        StandSettingsCard(
            title: BoyisoBranding.primaryName,
            subtitle: BoyisoBranding.descriptor,
            systemImage: "waveform.and.magnifyingglass",
            usesBoyisoIcon: true,
            accent: accent
        ) {
            NavigationLink {
                BoyisoView(service: boyiso, accent: accent)
            } label: {
                SettingsNavigationRow(
                    title: "연결 설정",
                    value: boyiso.statusText,
                    systemImage: boyiso.isEnabled
                        ? "antenna.radiowaves.left.and.right"
                        : "antenna.radiowaves.left.and.right.slash",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            SettingsHelpText(
                "Wi-Fi와 Bluetooth를 함께 사용하며 같은 사건은 한 번만 표시합니다."
            )
        }
    }

    private var musicCard: some View {
        let channels = store.value.internetRadioChannels
        let channelCount = store.value.homeMusicChannels.count
        let activeRadioTitle = channels.first { channel in
            radio.state.isActive && radio.activeChannelID == channel.id
        }?.displayName

        return StandSettingsCard(
            title: "음악",
            subtitle: model.activeExternalMusicService.map {
                "\($0.displayName) 재생 중"
            } ?? activeRadioTitle.map { "\($0) 재생 중" }
                ?? "\(channelCount)개 채널 · 한곳에서 바로 전환",
            systemImage: "music.note.list",
            accent: accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("홈 음악 채널 순서")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.52))

                ForEach(Array(store.value.homeMusicChannels.enumerated()), id: \.element.id) { index, selection in
                    VStack(spacing: 8) {
                        homeMusicOrderRow(selection)
                            .onDrag {
                                draggedHomeMusicChannelID = selection.id
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                return NSItemProvider(object: selection.id as NSString)
                            }
                            .onDrop(
                                of: [UTType.text],
                                delegate: HomeMusicChannelDropDelegate(
                                    targetIndex: index,
                                    draggedID: $draggedHomeMusicChannelID,
                                    move: model.moveHomeMusicChannel(id:to:)
                                )
                            )

                        if showsRadioEditor(after: selection) {
                            inlineRadioEditor
                        }
                    }
                }

                SettingsHelpText("길게 눌러 홈 순서를 바꾸고, 라디오의 연필을 누르면 같은 자리에서 바로 수정할 수 있습니다.")

                HStack(spacing: 8) {
                    SettingsInlineButton(
                        title: "채널 내보내기",
                        systemImage: "square.and.arrow.up",
                        accent: accent,
                        action: beginExportingRadioPresets
                    )
                    .accessibilityHint("등록한 라디오 채널을 파일로 저장합니다")

                    SettingsInlineButton(
                        title: "채널 가져오기",
                        systemImage: "square.and.arrow.down",
                        accent: accent
                    ) {
                        showsRadioImporter = true
                    }
                    .accessibilityHint("다른 기기에서 내보낸 라디오 채널 파일을 불러옵니다")
                }

                if let radioImportErrorMessage {
                    Label(radioImportErrorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            SettingsHelpText(
                model.externalMusicMessage
                    ?? "Apple Music은 재생 중인 음악, 보관함의 임의 음악, Apple 추천 순서로 바로 재생합니다. 재생 중에는 잠꼬대·코골이 감지와 녹음을 잠시 멈춥니다."
            )

        }
    }

    @ViewBuilder
    private func homeMusicOrderRow(_ selection: HomeMusicChannelSelection) -> some View {
        if selection.kind == .internetRadio {
            internetRadioOrderRow(selection)
        } else if let service = externalMusicService(for: selection) {
            externalMusicOrderRow(service)
        }
    }

    private func externalMusicOrderRow(_ service: ExternalMusicService) -> some View {
        let isActive = model.activeExternalMusicService == service

        return Button {
            model.toggleExternalMusicPlayback(service)
        } label: {
            HStack(spacing: 10) {
                Image(
                    systemName: isActive && model.externalMusicPlaybackState == .playing
                        ? "pause.circle.fill"
                        : service.systemImage
                )
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isActive ? accent : .white.opacity(0.72))
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(service.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(externalMusicServiceSubtitle(service, isActive: isActive))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.54))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.38))
                    .frame(width: 30, height: 44)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 58)
            .background(
                isActive ? accent.opacity(0.15) : Color.white.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("두 번 탭해 재생하거나 길게 눌러 홈 순서를 바꿉니다")
    }

    private func internetRadioOrderRow(_ selection: HomeMusicChannelSelection) -> some View {
        let channel = selection.radioID.flatMap(store.value.internetRadioChannel(id:))
        let isActive = channel.map { radio.activeChannelID == $0.id } ?? false

        return HStack(spacing: 8) {
            Button {
                if let channel {
                    model.toggleInternetRadioPlayback(channelID: channel.id)
                } else {
                    beginAddingRadioChannel(slot: selection.radioSlot)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: channel == nil ? "plus.circle.fill" : radioButtonImage(isActive: isActive))
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(channel == nil ? .white.opacity(0.44) : (isActive ? accent : .white.opacity(0.72)))
                        .frame(width: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel?.displayName ?? "인터넷 라디오")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(channel.map { _ in radioStatusText(isActive: isActive) } ?? "등록을 기다림")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.52))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let channel {
                Button {
                    beginEditingRadioChannel(channel, slot: selection.radioSlot)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 42, height: 44)
                        .background(.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(channel.displayName) 수정")
            }

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.38))
                .frame(width: 30, height: 44)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 58)
        .background(
            isActive ? accent.opacity(0.15) : Color.white.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 13)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .stroke(isActive ? accent.opacity(0.30) : .white.opacity(0.06), lineWidth: 1)
        }
    }

    private func externalMusicService(
        for selection: HomeMusicChannelSelection
    ) -> ExternalMusicService? {
        switch selection.kind {
        case .appleMusic: .appleMusic
        case .appleClassical: .appleClassical
        case .internetRadio: nil
        }
    }

    private func showsRadioEditor(after selection: HomeMusicChannelSelection) -> Bool {
        guard radioEditorVisible, selection.kind == .internetRadio else { return false }
        if let editingRadioChannel {
            return selection.radioID == editingRadioChannel.id
        }
        return selection.radioID == nil && selection.radioSlot == editingRadioSlot
    }

    private func externalMusicServiceSubtitle(
        _ service: ExternalMusicService,
        isActive: Bool
    ) -> String {
        switch service {
        case .appleMusic, .appleClassical:
            if isActive, let title = model.externalMusicTrackTitle { return title }
            switch model.externalMusicPlaybackState {
            case .loading: return "Apple Music 준비 중"
            case .paused where isActive: return "일시 정지 · 누르면 이어서 재생"
            case .playing where isActive: return "S.tand 안에서 재생 중"
            default:
                return service == .appleClassical
                    ? "재생 중 · 보관함 클래식 · 추천 순서"
                    : "재생 중 · 보관함 랜덤 · 추천 순서"
            }
        }
    }

    private var inlineRadioEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    editingRadioChannel == nil ? "인터넷 라디오 등록" : "인터넷 라디오 수정",
                    systemImage: editingRadioChannel == nil ? "plus.circle.fill" : "pencil.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                Spacer()
                Button("닫기", action: closeInlineRadioEditor)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.64))
                    .frame(minWidth: 44, minHeight: 44)
            }

            TextField("이름 (선택)", text: $radioDraftName)
                .textInputAutocapitalization(.never)
                .focused($focusedRadioField, equals: .name)
                .padding(11)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            TextField("http:// 또는 https://…", text: $radioDraftAddress, axis: .vertical)
                .keyboardType(.URL)
                .textContentType(.URL)
                .accessibilityIdentifier("internet-radio-address-field")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedRadioField, equals: .address)
                .lineLimit(1...3)
                .padding(11)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            if let radioValidationMessage {
                Label(radioValidationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 6) {
                PasteButton(payloadType: String.self) { values in
                    guard let pasted = values.first else { return }
                    radioDraftAddress = pasted
                    radioValidationMessage = nil
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .frame(minWidth: 38, minHeight: 38)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .accessibilityLabel("주소 붙여넣기")

                Button {
                    focusedRadioField = nil
                    showsRadioBrowser = true
                } label: {
                    Label("찾기", systemImage: "safari.fill")
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let editingRadioChannel {
                    Button(role: .destructive) {
                        pendingRadioDeletion = editingRadioChannel
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("\(editingRadioChannel.displayName) 삭제")
                }

                Button(action: saveInlineRadioChannel) {
                    Label("저장", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(accent)
            }
        }
        .padding(12)
        .id("inline-radio-editor")
        .background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .onChange(of: radioDraftName) { _, _ in radioValidationMessage = nil }
        .onChange(of: radioDraftAddress) { _, _ in radioValidationMessage = nil }
    }

    private func radioButtonImage(isActive: Bool) -> String {
        guard isActive else { return "play.circle.fill" }
        return switch radio.state {
        case .loading, .reconnecting: "xmark.circle.fill"
        case .playing: "stop.circle.fill"
        case .idle, .failed: "play.circle.fill"
        }
    }

    private func radioStatusText(isActive: Bool) -> String {
        guard isActive else { return "대기 중" }
        return switch radio.state {
        case .idle: "대기 중"
        case .loading: "연결 중"
        case .playing: "재생 중"
        case .reconnecting: "자동 재연결 중"
        case .failed: "연결 실패"
        }
    }

    private func beginAddingRadioChannel(slot: Int?) {
        editingRadioChannel = nil
        editingRadioSlot = slot
        radioDraftName = ""
        radioDraftAddress = ""
        radioValidationMessage = nil
        withAnimation(.easeInOut(duration: 0.22)) { radioEditorVisible = true }
    }

    private func beginEditingRadioChannel(
        _ channel: InternetRadioConfiguration,
        slot: Int?
    ) {
        editingRadioChannel = channel
        editingRadioSlot = slot
        radioDraftName = channel.displayName
        radioDraftAddress = channel.urlString
        radioValidationMessage = nil
        withAnimation(.easeInOut(duration: 0.22)) { radioEditorVisible = true }
    }

    private func closeInlineRadioEditor() {
        focusedRadioField = nil
        withAnimation(.easeInOut(duration: 0.22)) { radioEditorVisible = false }
        editingRadioChannel = nil
        editingRadioSlot = nil
        radioDraftName = ""
        radioDraftAddress = ""
        radioValidationMessage = nil
    }

    private func saveInlineRadioChannel() {
        do {
            let saved = try editingRadioChannel?.updated(
                displayName: radioDraftName,
                urlString: radioDraftAddress
            ) ?? InternetRadioConfiguration(
                displayName: radioDraftName,
                urlString: radioDraftAddress
            )

            if editingRadioChannel == nil {
                let requestedHomeIndex = editingRadioSlot.flatMap { slot in
                    store.value.homeMusicChannels.firstIndex {
                        $0.kind == .internetRadio && $0.radioSlot == slot
                    }
                }
                model.addInternetRadioChannel(
                    saved,
                    select: store.value.internetRadioChannels.isEmpty
                )
                guard store.value.internetRadioChannel(id: saved.id) != nil else {
                    throw InternetRadioConfigurationError.channelLimitReached
                }
                if let requestedHomeIndex,
                   let addedSelection = store.value.homeMusicChannels.first(where: {
                       $0.radioID == saved.id
                   }) {
                    _ = model.moveHomeMusicChannel(
                        id: addedSelection.id,
                        to: requestedHomeIndex
                    )
                }
            } else if !model.updateInternetRadioChannel(saved) {
                model.addInternetRadioChannel(saved, select: false)
                guard store.value.internetRadioChannel(id: saved.id) != nil else {
                    throw InternetRadioConfigurationError.channelLimitReached
                }
            }
            closeInlineRadioEditor()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            radioValidationMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func pasteRadioAddress() {
        guard let pasted = UIPasteboard.general.string else { return }
        radioDraftAddress = pasted
        radioValidationMessage = nil
    }

    private func beginExportingRadioPresets() {
        radioImportErrorMessage = nil
        do {
            let data = try model.exportInternetRadioPresetData()
            radioExportDocument = InternetRadioPresetDocument(data: data)
            showsRadioExporter = true
        } catch {
            radioImportErrorMessage = error.localizedDescription
        }
    }

    private func handleRadioImportResult(_ result: Result<URL, Error>) {
        radioImportErrorMessage = nil
        switch result {
        case .success(let url):
            let accessedResource = url.startAccessingSecurityScopedResource()
            defer {
                if accessedResource { url.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: url) else {
                radioImportErrorMessage = InternetRadioPresetError.decodingFailed.localizedDescription
                return
            }
            switch model.parseInternetRadioPresetPreview(from: data) {
            case .success(let preview):
                radioImportPreview = preview
            case .failure(let error):
                radioImportErrorMessage = error.localizedDescription
            }
        case .failure:
            radioImportErrorMessage = "파일을 열 수 없습니다."
        }
    }

    private var informationCard: some View {
        StandSettingsCard(
            title: "정보",
            subtitle: "개인정보, 저작권과 앱 정보를 확인합니다",
            systemImage: "info.circle.fill",
            accent: accent
        ) {
            SettingsInfoRow(
                title: "버전",
                value: AppVersion.display,
                systemImage: "app.badge",
                accent: accent
            )

            #if targetEnvironment(macCatalyst)
            Toggle(isOn: Binding(
                get: { macUpdater.automaticDownloadEnabled },
                set: macUpdater.setAutomaticDownloadEnabled
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("업데이트 자동 다운로드")
                    Text(macUpdater.automaticDownloadStatusText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .disabled(macUpdater.availability != .ready)

            Button {
                macUpdater.checkForUpdatesManually()
            } label: {
                SettingsNavigationRow(
                    title: "업데이트 확인",
                    value: macUpdater.statusText,
                    systemImage: "arrow.triangle.2.circlepath",
                    accent: accent
                )
            }
            .buttonStyle(.plain)
            .disabled(!macUpdater.canCheckManually)

            if let updaterDetail = macUpdater.detailText {
                Text(updaterDetail)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.55))
            }
            #endif

            Link(destination: URL(string: "https://github.com/armsone")!) {
                SettingsNavigationRow(
                    title: "만든 사람",
                    value: "armsone · GitHub",
                    systemImage: "person.crop.circle",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            Link(destination: URL(string: "https://nasfinder.com")!) {
                SettingsNavigationRow(
                    title: "공식 사이트",
                    value: "nasfinder.com",
                    systemImage: "globe",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                ClockFontLicensesView(accent: accent)
            } label: {
                SettingsNavigationRow(
                    title: "내장 폰트 저작권",
                    value: "원문 포함",
                    systemImage: "doc.text",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            Link(destination: URL(string: "https://open-meteo.com/")!) {
                SettingsNavigationRow(
                    title: "날씨 데이터",
                    value: "Open-Meteo",
                    systemImage: "cloud",
                    accent: accent
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                Label("오디오는 이 기기에서 처리하고 로컬에만 저장합니다.", systemImage: "lock.shield.fill")
                Label("함께 있는 사람에게 녹음 사실을 먼저 알려 주세요.", systemImage: "person.2.fill")
                Label("충전 중인 기기와 플래시를 침구로 덮지 마세요.", systemImage: "thermometer.medium")
            }
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.62))

            Button(role: .destructive) {
                confirmsRestore = true
            } label: {
                Label("추천 설정 복원", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red.opacity(0.88))
        }
    }

    private var cameraAmbientStatusText: String {
        switch runtime.ambientCameraState {
        case .disabled: return "사용 안 함"
        case .permissionNeeded: return "처음 켤 때 사용 이유를 설명하고 권한을 요청합니다"
        case .denied: return "카메라 권한이 꺼져 있어 다른 신호만 사용합니다"
        case .measuring: return "약 1초 동안 평균 밝기만 확인 중"
        case .ready:
            if let reading = runtime.lastAmbientBrightnessReading {
                return "최근 확인 · \(reading.isDark ? "어두움" : "밝음") · 사진 저장 안 함"
            }
            return "자동 매이트 모드에서 주기적으로 잠깐 확인"
        case .unavailable: return "이 기기에서는 사용할 수 없어 다른 신호만 사용합니다"
        }
    }

    private var microphonePermissionText: String {
        guard store.value.soundSensingEnabled else { return "사용하지 않음" }
        return switch runtime.microphoneAccess {
        case .granted: "매이트 모드에서 잠꼬대와 코골이를 감지"
        case .denied: "권한이 꺼져 있어 시스템 설정에서 허용 필요"
        case .unknown: "처음 켤 때 마이크 권한을 요청"
        }
    }

    private var locationPermissionText: String {
        guard store.value.weatherLocationEnabled else { return "사용하지 않음" }
        return switch weather.locationAuthorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: "현재 위치의 날씨를 표시"
        case .denied, .restricted: "권한이 꺼져 있어 시스템 설정에서 허용 필요"
        case .notDetermined: "처음 켤 때 위치 권한을 요청"
        @unknown default: "위치 권한 상태를 확인할 수 없음"
        }
    }

    private func setCameraPermissionEnabled(_ enabled: Bool) {
        if enabled, runtime.ambientCameraState == .denied {
            openSystemSettings()
            return
        }
        model.setAmbientCameraSensingEnabled(enabled)
    }

    private func setMicrophonePermissionEnabled(_ enabled: Bool) {
        guard enabled else {
            model.setSoundSensingEnabled(false)
            return
        }
        if runtime.microphoneAccess == .denied {
            openSystemSettings()
            return
        }
        model.audio.requestAccess { granted in
            if granted {
                model.setSoundSensingEnabled(true)
            }
        }
    }

    private func setLocationPermissionEnabled(_ enabled: Bool) {
        if enabled,
           [.denied, .restricted].contains(weather.locationAuthorizationStatus) {
            openSystemSettings()
            return
        }
        model.setWeatherLocationEnabled(enabled)
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }

}

private struct HomeMusicChannelDropDelegate: DropDelegate {
    let targetIndex: Int
    @Binding var draggedID: String?
    let move: (String, Int) -> Bool

    func dropEntered(info: DropInfo) {
        guard let draggedID else { return }
        if move(draggedID, targetIndex) {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

@MainActor
private final class SettingsRuntimeState: ObservableObject {
    @Published private(set) var isNightSessionActive: Bool
    @Published private(set) var environmentDisplayMode: EnvironmentDisplayMode
    @Published private(set) var ambientCameraState: AmbientCameraState
    @Published private(set) var lastAmbientBrightnessReading: AmbientBrightnessReading?
    @Published private(set) var microphoneAccess: MicrophoneAccess

    init(model: StandViewModel) {
        isNightSessionActive = model.isNightSessionActive
        environmentDisplayMode = model.environmentDisplayMode
        ambientCameraState = model.ambientCameraState
        lastAmbientBrightnessReading = model.lastAmbientBrightnessReading
        microphoneAccess = model.audio.microphoneAccess

        model.$isNightSessionActive
            .removeDuplicates()
            .assign(to: &$isNightSessionActive)
        model.$environmentDisplayMode
            .removeDuplicates()
            .assign(to: &$environmentDisplayMode)
        model.$ambientCameraState
            .removeDuplicates()
            .assign(to: &$ambientCameraState)
        model.$lastAmbientBrightnessReading
            .removeDuplicates()
            .assign(to: &$lastAmbientBrightnessReading)
        model.audio.$microphoneAccess
            .removeDuplicates()
            .assign(to: &$microphoneAccess)
    }
}

private extension View {
    @ViewBuilder
    func standAdaptiveCover<CoverContent: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> CoverContent
    ) -> some View {
        #if targetEnvironment(macCatalyst)
        sheet(isPresented: isPresented, content: content)
        #else
        fullScreenCover(isPresented: isPresented, content: content)
        #endif
    }
}

private struct SettingsAudioStatusView: View {
    @ObservedObject var audio: AudioCaptureService
    let isNightSessionActive: Bool
    let environmentDisplayMode: EnvironmentDisplayMode
    let accent: Color
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AudioLevelMeter(level: audio.normalizedLevel, accent: accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(statusDetail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            if audio.microphoneAccess == .denied {
                SettingsInlineButton(
                    title: "마이크 권한 열기",
                    systemImage: "gear",
                    accent: accent,
                    action: openSettings
                )
            }
        }
    }

    private var statusTitle: String {
        if !isNightSessionActive { return "감지 멈춤" }
        if environmentDisplayMode == .stand { return "오브제 모드" }
        return switch audio.state {
        case .stopped: "마이크 대기"
        case .starting: "마이크 준비 중"
        case .monitoring: audio.isWritingClip ? "소리 저장 중" : "소리 감지 중"
        case .failed: "소리 감지 안 됨"
        }
    }

    private var statusDetail: String {
        if isNightSessionActive, environmentDisplayMode == .stand {
            return "소리와 뒤척임 감시는 매이트 모드에서만 작동합니다."
        }
        switch audio.state {
        case .failed(let message): return message
        default:
            if let classification = audio.lastClassifiedSound {
                return "최근 감지 · \(classification.kind.settingsDisplayName)"
            }
            if audio.state == .monitoring, audio.noiseCalibrationProgress < 1 {
                return "방 소리 익히는 중 · \(Int((audio.noiseCalibrationProgress * 100).rounded()))%"
            }
            if let floor = audio.adaptiveNoiseFloorDB {
                return "자동 적응 완료 · 평소 \(Int(floor.rounded())) dB"
            }
            return audio.microphoneAccess == .denied
                ? "설정에서 마이크 권한을 허용해 주세요."
                : "레벨 \(Int((audio.normalizedLevel * 100).rounded()))%"
        }
    }
}

private struct StandSettingsBackground: View {
    let accent: Color

    var body: some View {
        ZStack {
            Color(red: 0.115, green: 0.085, blue: 0.078)
            LinearGradient(
                colors: [
                    accent.opacity(0.20),
                    Color(red: 0.16, green: 0.115, blue: 0.10),
                    Color(red: 0.085, green: 0.075, blue: 0.075)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [accent.opacity(0.24), accent.opacity(0.06), .clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 640
            )
            .blendMode(.screen)
        }
        .ignoresSafeArea()
    }
}

private struct SettingsHero: View {
    let isNightSessionActive: Bool
    let environmentDisplayMode: EnvironmentDisplayMode
    @Binding var modePreference: StandModePreference
    let accent: Color

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                STandBrandIcon(size: 58)

                VStack(alignment: .leading, spacing: 5) {
                    Text("S.tand")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("낮에는 오브제\n밤에는 매이트")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                StatusPill(
                    title: isNightSessionActive ? environmentText : "S.tand 멈춤",
                    systemImage: isNightSessionActive
                        ? (environmentDisplayMode == .stand ? "sun.max.fill" : "moon.stars.fill")
                        : "pause.circle.fill",
                    active: isNightSessionActive,
                    accent: accent
                )
                .accessibilityElement(children: .combine)
            }

            Picker("화면 모드 유지", selection: $modePreference) {
                ForEach(StandModePreference.allCases) { preference in
                    Text(preference.title).tag(preference)
                }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .disabled(!isNightSessionActive)
            .accessibilityHint("자동 전환 또는 오브제와 매이트 모드 유지를 선택합니다")
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [.white.opacity(0.18), accent.opacity(0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        }
    }

    private var environmentText: String {
        switch environmentDisplayMode {
        case .sleeping: "매이트 모드"
        case .stand: "오브제 모드"
        }
    }
}

private struct StatusPill: View {
    let title: String
    let systemImage: String
    let active: Bool
    let accent: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? accent : .white.opacity(0.58))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                (active ? accent.opacity(0.15) : Color.white.opacity(0.07)),
                in: Capsule()
            )
    }
}

private struct ThemePalettePicker: View {
    @Binding var selection: StandDisplayTheme

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 72), spacing: 10)],
            spacing: 10
        ) {
            ForEach(StandDisplayTheme.allCases, id: \.self) { theme in
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { selection = theme }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .fill(theme.accentColor)
                            Circle()
                                .fill(.white.opacity(theme == .grayscale ? 0.12 : 0.18))
                                .frame(width: 14, height: 14)
                                .offset(x: -7, y: -7)
                            if selection == theme {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(theme == .grayscale ? .black : .white)
                            }
                        }
                        .frame(width: 38, height: 38)
                        .overlay {
                            Circle()
                                .stroke(.white.opacity(selection == theme ? 0.9 : 0.18), lineWidth: selection == theme ? 2 : 1)
                        }

                        Text(theme.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        selection == theme ? theme.accentColor.opacity(0.12) : .white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(theme.title) 테마")
                .accessibilityAddTraits(selection == theme ? .isSelected : [])
            }
        }
    }
}

private struct StandSettingsCard<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let usesBoyisoIcon: Bool
    let accent: Color
    @ViewBuilder let content: Content

    init(
        title: String,
        subtitle: String,
        systemImage: String,
        usesBoyisoIcon: Bool = false,
        accent: Color,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.usesBoyisoIcon = usesBoyisoIcon
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Group {
                    if usesBoyisoIcon {
                        BoyisoBabyFaceIcon(lineWidth: 1.6)
                            .padding(7)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                    .foregroundStyle(accent)
                    .frame(width: 34, height: 34)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(15)

            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(height: 1)
                .padding(.horizontal, 15)

            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(15)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [.white.opacity(0.16), .white.opacity(0.085)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        }
    }
}

private struct SettingsFieldLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.76))
            .padding(.top, 1)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    @Binding var isOn: Bool
    let accent: Color

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 11) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? accent : .white.opacity(0.54))
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .tint(accent)
    }
}

private struct SettingsSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.01
    let accent: Color
    var leadingLabel: String?
    var trailingLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(accent.opacity(0.88))
            }

            Slider(value: $value, in: range, step: step)
                .tint(accent)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)

            if leadingLabel != nil || trailingLabel != nil {
                HStack {
                    Text(leadingLabel ?? "")
                    Spacer()
                    Text(trailingLabel ?? "")
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.58))
            }
        }
    }
}

private struct SettingsNavigationRow: View {
    let title: String
    let value: String
    let systemImage: String
    let accent: Color

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 30, height: 30)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(value)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.28))
        }
        .contentShape(Rectangle())
    }
}

private struct SettingsInfoRow: View {
    let title: String
    let value: String
    let systemImage: String
    let accent: Color

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: systemImage)
                .foregroundStyle(accent)
                .frame(width: 28)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.68))
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct SettingsInlineButtonLabel: View {
    let title: String
    let systemImage: String
    let accent: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(accent.opacity(0.18), lineWidth: 1)
            }
    }
}

private struct SettingsInlineButton: View {
    let title: String
    let systemImage: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsInlineButtonLabel(title: title, systemImage: systemImage, accent: accent)
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsHelpText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsBrightnessRuleControl: View {
    let currentBrightness: Double
    @Binding var threshold: Double
    let accent: Color
    @State private var trackFrame = CGRect.zero
    @State private var interactionPhase: BrightnessRuleGesturePhase = .undecided

    private let coordinateSpaceName = "settingsBrightnessRule"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("매이트", systemImage: "moon.fill")
                    .foregroundStyle(threshold < currentBrightness ? accent : .white.opacity(0.42))
                Spacer()
                Text("밝기 기준")
                    .foregroundStyle(.white.opacity(0.48))
                Spacer()
                Label("오브제", systemImage: "sun.max.fill")
                    .foregroundStyle(threshold >= currentBrightness ? accent : .white.opacity(0.42))
            }
            .font(.caption.weight(.semibold))

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let thresholdX = max(0, width - 2) * threshold
                let brightnessX = max(0, width - 8) * currentBrightness

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.09))
                        .frame(height: 8)
                    Capsule()
                        .fill(accent.opacity(0.42))
                        .frame(width: max(4, thresholdX), height: 8)
                    Rectangle()
                        .fill(.white.opacity(0.84))
                        .frame(width: 2, height: 22)
                        .offset(x: thresholdX)
                    Circle()
                        .fill(accent)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.white.opacity(0.38), lineWidth: 1))
                        .offset(x: brightnessX)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .background {
                    GeometryReader { trackProxy in
                        Color.clear.preference(
                            key: BrightnessRuleTrackFramePreferenceKey.self,
                            value: trackProxy.frame(in: .named(coordinateSpaceName))
                        )
                    }
                }
            }
            .frame(height: 32)

            Text("현재 \(Int((currentBrightness * 100).rounded()))% · 기준 \(Int((threshold * 100).rounded()))% · \(modeText)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.white.opacity(0.54))
        }
        .padding(12)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
        .contentShape(RoundedRectangle(cornerRadius: 15))
        .coordinateSpace(name: coordinateSpaceName)
        .onPreferenceChange(BrightnessRuleTrackFramePreferenceKey.self) { trackFrame = $0 }
        .simultaneousGesture(interactionGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("밝기 기준")
        .accessibilityValue("현재 \(Int(currentBrightness * 100))퍼센트, 기준 \(Int(threshold * 100))퍼센트, \(modeText)")
        .accessibilityHint("좌우로 밀어 조절하거나 탭하여 매이트와 오브제를 전환합니다")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: threshold = min(1, threshold + 0.05)
            case .decrement: threshold = max(0, threshold - 0.05)
            @unknown default: break
            }
        }
    }

    private var modeText: String {
        threshold < currentBrightness ? "매이트 모드" : "오브제 모드"
    }

    private var interactionGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceName))
            .onChanged { value in
                updateInteraction(
                    translation: value.translation,
                    startLocation: value.startLocation,
                    currentLocation: value.location
                )
            }
            .onEnded { value in
                finishInteraction(
                    translation: value.translation,
                    currentLocation: value.location
                )
            }
    }

    private func updateInteraction(
        translation: CGSize,
        startLocation: CGPoint,
        currentLocation: CGPoint
    ) {
        if interactionPhase == .undecided {
            guard BrightnessRuleInteractionPolicy.hasReachedDecisionDistance(translation) else {
                return
            }
            interactionPhase = BrightnessRuleInteractionPolicy.isDirectHorizontalDrag(
                translation: translation
            ) && trackFrame.contains(startLocation)
                ? .draggingTrack
                : .ignored
        }

        guard interactionPhase == .draggingTrack else { return }
        threshold = BrightnessThresholdPolicy.value(
            locationX: currentLocation.x - trackFrame.minX,
            width: trackFrame.width
        )
    }

    private func finishInteraction(translation: CGSize, currentLocation: CGPoint) {
        if interactionPhase == .draggingTrack {
            threshold = BrightnessThresholdPolicy.value(
                locationX: currentLocation.x - trackFrame.minX,
                width: trackFrame.width
            )
        } else if interactionPhase == .undecided,
                  BrightnessRuleInteractionPolicy.isTap(translation) {
            toggleMode()
        }
        interactionPhase = .undecided
    }

    private func toggleMode() {
        withAnimation(.easeInOut(duration: 0.22)) {
            threshold = BrightnessThresholdPolicy.valueAfterTap(
                currentBrightness: currentBrightness,
                threshold: threshold
            )
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

private struct AudioLevelMeter: View {
    let level: Double
    let accent: Color

    var body: some View {
        ZStack(alignment: .bottom) {
            Capsule()
                .fill(.white.opacity(0.08))
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.42), accent],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )
                .frame(height: max(4, 58 * min(1, max(0, level))))
        }
        .frame(width: 12, height: 58)
        .animation(.linear(duration: 0.12), value: level)
        .accessibilityLabel("감지 레벨 \(Int(level * 100))퍼센트")
    }
}

private struct ClockFontSelectionView: View {
    @ObservedObject var store: SettingsStore
    var forLandscapeDigitsOnly: Bool = false
    let accent: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedChoice: ClockFontChoice {
        forLandscapeDigitsOnly ? store.value.flipDigitFont : store.value.clockFont
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 3
        )
    }

    var body: some View {
        ZStack {
            StandSettingsBackground(accent: accent)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(ClockFontChoice.allCases) { choice in
                        Button {
                            if forLandscapeDigitsOnly {
                                store.value.flipDigitFont = choice
                            } else {
                                store.value.clockFont = choice
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            ClockFontGridTile(
                                choice: choice,
                                selected: selectedChoice == choice,
                                accent: accent
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
        .navigationTitle(forLandscapeDigitsOnly ? "플립 시계 숫자 글꼴 (가로)" : "시계 글꼴")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.black.opacity(0.86), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct ClockFontGridTile: View {
    let choice: ClockFontChoice
    let selected: Bool
    let accent: Color

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .white.opacity(0.065)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .mask {
                        VStack(spacing: 2) {
                            Rectangle()
                            Rectangle()
                        }
                    }

                Text("12:34")
                    .font(choice.font(size: 23))
                    .minimumScaleFactor(0.62)
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.88))
                    .offset(y: choice.clockVerticalOffset(size: 23))
                    .mask(FlipTextSplitMask(gap: 2))
            }
            .frame(height: 52)

            HStack(spacing: 4) {
                Text(choice.displayName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(accent)
                }
            }
        }
        .padding(8)
        .background(selected ? accent.opacity(0.15) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .stroke(selected ? accent.opacity(0.48) : .white.opacity(0.07), lineWidth: 1)
        }
        .accessibilityLabel("\(choice.displayName) 플립시계 미리보기\(selected ? ", 선택됨" : "")")
    }
}

private extension SleepSoundKind {
    var settingsDisplayName: String {
        switch self {
        case .snore: "코골이"
        case .sleepTalk: "잠꼬대 후보"
        case .movement: "뒤척임"
        case .other: "기타 소리"
        }
    }
}

private struct ClockFontLicensesView: View {
    let accent: Color
    private let bundledFonts = ClockFontChoice.allCases.filter { $0 != .systemRounded }

    var body: some View {
        List {
            Section {
                Text("S.tand는 시계 표시를 위해 HanClip에서 검증해 보관한 프리텐다드, 카카오 Big Sans, 나눔고딕, 태나다, 검은고딕, 도현, 페이퍼로지 Bold, 넥슨 Lv.1 고딕, Poppins의 원본 서체 파일을 수정하지 않고 포함합니다.")
                Text("프리텐다드, 카카오 Big Sans, 나눔고딕, 태나다, 검은고딕, 도현, 페이퍼로지와 Poppins는 SIL Open Font License 1.1에 따라 앱·소프트웨어 번들 및 임베딩이 허용됩니다. 서체 파일 자체를 단독 판매하지 않으며, 각 저작권 고지와 라이선스 전문을 앱 번들에 함께 보관합니다.")
                Text("페이퍼로지는 제작자의 공식 저장소에서 배포한 1.001 Bold 원본이며, Poppins는 Google Fonts 공식 저장소의 Regular 원본입니다. 넥슨 Lv.1 고딕의 저작권은 NEXON Korea에 있으며 공식 이용 조건에 따라 원본 파일과 저작권 안내를 함께 번들합니다.")
            } header: {
                Text("내장 폰트 저작권")
            }

            Section("라이선스 전문") {
                ForEach(bundledFonts) { font in
                    NavigationLink(font.displayName) {
                        FontLicenseDetailView(font: font, accent: accent)
                    }
                }
            }

            Section {
                Text("시스템 둥근체는 iOS 시스템 서체이며 S.tand 앱 번들에 별도 서체 파일로 포함하지 않습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StandSettingsBackground(accent: accent))
        .navigationTitle("폰트 저작권")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FontLicenseDetailView: View {
    let font: ClockFontChoice
    let accent: Color

    var body: some View {
        ZStack {
            StandSettingsBackground(accent: accent)
            ScrollView {
                Text(licenseText)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .navigationTitle(font.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var licenseText: String {
        guard let filename = font.licenseFilename,
              let url = Bundle.main.url(forResource: filename, withExtension: "txt")
                ?? Bundle.main.url(
                    forResource: filename,
                    withExtension: "txt",
                    subdirectory: "FontLicenses"
                ),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            return "라이선스 전문을 불러올 수 없습니다."
        }
        return text
    }
}

private struct InternetRadioEditorRoute: Hashable {
    let routeID = UUID()
    let configuration: InternetRadioConfiguration?
    let initialAddress: String
    let suggestedName: String

    init(
        configuration: InternetRadioConfiguration? = nil,
        initialAddress: String = "",
        suggestedName: String = ""
    ) {
        self.configuration = configuration
        self.initialAddress = initialAddress
        self.suggestedName = suggestedName
    }
}

private enum InternetRadioManagementDestination: Hashable {
    case editor(InternetRadioEditorRoute)
}

@MainActor
struct InternetRadioChannelManagementView: View {
    private let model: StandViewModel
    @ObservedObject private var store: SettingsStore
    @ObservedObject private var radio: InternetRadioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var path: [InternetRadioManagementDestination] = []
    @State private var showsBrowser = false
    @State private var pendingDeletion: InternetRadioConfiguration?

    init(model: StandViewModel) {
        self.model = model
        _store = ObservedObject(wrappedValue: model.settings)
        _radio = ObservedObject(wrappedValue: model.radio)
    }

    private var accent: Color {
        store.value.displayTheme.accentColor
    }

    private var channels: [InternetRadioConfiguration] {
        store.value.internetRadioChannels
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if channels.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("저장한 채널이 없습니다", systemImage: "radio")
                        } description: {
                            Text("직접 이용할 수 있는 HTTP 또는 HTTPS 스트림 주소를 추가해 주세요.")
                        } actions: {
                            Button {
                                addChannel()
                            } label: {
                                Label("첫 채널 추가", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(channels) { channel in
                            channelRow(channel)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDeletion = channel
                                    } label: {
                                        Label("삭제", systemImage: "trash")
                                    }

                                    Button {
                                        edit(channel)
                                    } label: {
                                        Label("수정", systemImage: "pencil")
                                    }
                                    .tint(accent)
                                }
                        }
                        .onMove(perform: moveChannels)
                    } header: {
                        Text("목록의 첫 두 채널이 홈에 표시됩니다")
                    } footer: {
                        Text("편집을 눌러 순서를 바꾸면 홈 라디오 패널 순서도 함께 바뀝니다.")
                    }
                }

                Section {
                    Button {
                        showsBrowser = true
                    } label: {
                        Label("웹에서 주소 찾기", systemImage: "safari.fill")
                    }
                    .accessibilityHint("앱 안의 브라우저에서 주소를 찾고 직접 복사합니다")
                } footer: {
                    Text("브라우저는 스트리밍 주소를 자동으로 감지하거나 채널에 입력하지 않습니다. 이용 권한이 있는 주소를 직접 복사한 뒤 채널 추가 화면에서 붙여넣어 주세요.")
                }

                Section("재생 안내") {
                    Label("라디오 재생 중에는 소리 감지와 녹음이 일시 중지됩니다.", systemImage: "waveform.slash")
                    Label("앱이 화면을 떠나면 라디오가 자동으로 멈춥니다.", systemImage: "iphone.slash")
                }
            }
            .scrollContentBackground(.hidden)
            .background(StandSettingsBackground(accent: accent))
            .navigationTitle("인터넷 라디오")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("완료") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if channels.count > 1 {
                        EditButton()
                    }
                    if channels.count < AppSettings.maximumInternetRadioChannelCount {
                        Button {
                            addChannel()
                        } label: {
                            Label("채널 추가", systemImage: "plus")
                        }
                        .accessibilityHint("이름과 HTTP 또는 HTTPS 스트림 주소를 직접 입력합니다")
                    }
                }
            }
            .navigationDestination(for: InternetRadioManagementDestination.self) { destination in
                switch destination {
                case .editor(let route):
                    InternetRadioChannelEditorView(
                        configuration: route.configuration,
                        initialAddress: route.initialAddress,
                        suggestedName: route.suggestedName,
                        accent: accent,
                        onSave: save,
                        onDelete: { channelID in
                            _ = model.removeInternetRadioChannel(id: channelID)
                        }
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(accent)
        .grayscale(store.value.displayTheme == .grayscale ? 1 : 0)
        .standAdaptiveCover(isPresented: $showsBrowser) {
            InternetRadioBrowserView(accent: accent)
        }
        .confirmationDialog(
            "\(pendingDeletion?.displayName ?? "이 채널")을 삭제할까요?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let channel = pendingDeletion {
                Button("채널 삭제", role: .destructive) {
                    delete(channel)
                    pendingDeletion = nil
                }
            }
            Button("취소", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("삭제한 채널 주소는 되돌릴 수 없습니다.")
        }
    }

    private func channelRow(_ channel: InternetRadioConfiguration) -> some View {
        let homeIndex = channels.firstIndex(where: { $0.id == channel.id })
        let isSelected = homeIndex.map { $0 < 2 } ?? false
        let isActive = radio.activeChannelID == channel.id

        return HStack(spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: isActive ? "antenna.radiowaves.left.and.right" : "radio.fill")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : .secondary)
                        .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.displayName)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        Text(channelStatus(channel, isActive: isActive))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(
                channelAccessibilityLabel(
                    channel,
                    isSelected: isSelected,
                    isActive: isActive
                )
            )
            .accessibilityHint(
                isSelected
                    ? "현재 홈에 표시되는 채널입니다"
                    : "편집에서 순서를 바꾸면 홈에 표시할 수 있습니다"
            )
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "채널 수정") {
                edit(channel)
            }

            Button {
                edit(channel)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(channel.displayName) 수정")
        }
        .contextMenu {
            Button {
                edit(channel)
            } label: {
                Label("채널 수정", systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingDeletion = channel
            } label: {
                Label("채널 삭제", systemImage: "trash")
            }
        }
    }

    private func channelStatus(
        _ channel: InternetRadioConfiguration,
        isActive: Bool
    ) -> String {
        if isActive {
            return switch radio.state {
            case .loading: "연결 중"
            case .reconnecting: "자동 재연결 중"
            case .playing: "재생 중"
            case .idle: "대기 중"
            case .failed: "연결 실패"
            }
        }
        return channel.streamURL.host ?? channel.urlString
    }

    private func channelAccessibilityLabel(
        _ channel: InternetRadioConfiguration,
        isSelected: Bool,
        isActive: Bool
    ) -> String {
        [
            channel.displayName,
            isSelected ? "홈 채널" : nil,
            isActive ? channelStatus(channel, isActive: true) : nil,
            channel.streamURL.host
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private func addChannel() {
        path.append(.editor(InternetRadioEditorRoute()))
    }

    private func edit(_ channel: InternetRadioConfiguration) {
        path.append(.editor(InternetRadioEditorRoute(configuration: channel)))
    }

    @discardableResult
    private func save(_ configuration: InternetRadioConfiguration) -> Bool {
        if store.value.internetRadioChannels.contains(where: { $0.id == configuration.id }) {
            if !model.updateInternetRadioChannel(configuration) {
                model.addInternetRadioChannel(configuration, select: true)
            }
        } else {
            model.addInternetRadioChannel(configuration, select: true)
        }
        return store.value.internetRadioChannel(id: configuration.id) != nil
    }

    private func delete(_ channel: InternetRadioConfiguration) {
        guard model.removeInternetRadioChannel(id: channel.id) != nil else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func moveChannels(from offsets: IndexSet, to destination: Int) {
        guard offsets.count == 1, let source = offsets.first, channels.indices.contains(source) else {
            return
        }
        let channel = channels[source]
        let adjustedDestination = source < destination ? destination - 1 : destination
        guard model.moveInternetRadioChannel(id: channel.id, to: adjustedDestination) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

@MainActor
struct InternetRadioChannelEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var address: String
    @State private var validationMessage: String?
    @State private var showsBrowser = false
    @State private var confirmsDeletion = false

    let configuration: InternetRadioConfiguration?
    let accent: Color
    let onSave: (InternetRadioConfiguration) -> Bool
    let onDelete: (UUID) -> Void

    init(
        configuration: InternetRadioConfiguration? = nil,
        initialAddress: String = "",
        suggestedName: String = "",
        accent: Color = .orange,
        onSave: @escaping (InternetRadioConfiguration) -> Bool,
        onDelete: @escaping (UUID) -> Void = { _ in }
    ) {
        self.configuration = configuration
        self.accent = accent
        self.onSave = onSave
        self.onDelete = onDelete
        _displayName = State(
            initialValue: configuration?.displayName
                ?? suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        _address = State(
            initialValue: initialAddress.isEmpty
                ? (configuration?.urlString ?? "")
                : initialAddress
        )
    }

    var body: some View {
        Form {
            Section {
                TextField("이름 (선택)", text: $displayName)
                    .textInputAutocapitalization(.never)
                    .accessibilityHint("비워 두면 인터넷 라디오로 저장됩니다")

                TextField("http:// 또는 https://…", text: $address, axis: .vertical)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(1...4)

                if let validationMessage {
                    Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityLabel("입력 오류, \(validationMessage)")
                }

                PasteButton(payloadType: String.self) { values in
                    guard let pasted = values.first else { return }
                    address = pasted
                    validationMessage = nil
                }
                .accessibilityLabel("복사한 주소 붙여넣기")
                .accessibilityHint("클립보드의 텍스트를 주소 입력란에 넣습니다")
            } header: {
                Text("채널 정보")
            } footer: {
                Text("직접 이용 권한을 확인한 HTTP 또는 HTTPS 스트림 주소만 등록해 주세요. HTTP 주소는 암호화되지 않습니다. 이름은 최대 30자, 주소는 최대 2,048자로 저장됩니다.")
            }

            Section {
                Button {
                    showsBrowser = true
                } label: {
                    Label("웹에서 주소 찾기", systemImage: "safari.fill")
                }
                .accessibilityHint("브라우저에서 주소를 찾고 직접 복사합니다")
            } footer: {
                Text("브라우저에서 이용 권한이 있는 주소를 직접 복사한 뒤 이 화면으로 돌아와 붙여넣어 주세요. 웹페이지 주소는 자동으로 입력되지 않습니다.")
            }

            Section("재생 중 동작") {
                Label("소리 감지와 수면 녹음은 일시 중지됩니다.", systemImage: "waveform.slash")
                Label("기기 움직임 감지는 계속됩니다.", systemImage: "gyroscope")
            }

            if let configuration {
                Section {
                    Button("이 채널 삭제", role: .destructive) {
                        confirmsDeletion = true
                    }
                    .accessibilityHint("확인 후 \(configuration.displayName) 채널을 삭제합니다")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(StandSettingsBackground(accent: accent))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(configuration == nil ? "채널 추가" : "채널 수정")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("저장", action: save)
                    .fontWeight(.semibold)
            }
        }
        .standAdaptiveCover(isPresented: $showsBrowser) {
            InternetRadioBrowserView(accent: accent)
        }
        .confirmationDialog(
            "\(configuration?.displayName ?? "이 채널")을 삭제할까요?",
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            if let configuration {
                Button("채널 삭제", role: .destructive) {
                    onDelete(configuration.id)
                    dismiss()
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("삭제한 채널 주소는 되돌릴 수 없습니다.")
        }
        .onChange(of: displayName) { _, _ in validationMessage = nil }
        .onChange(of: address) { _, _ in validationMessage = nil }
    }

    private func save() {
        do {
            let saved = try configuration?.updated(
                displayName: displayName,
                urlString: address
            ) ?? InternetRadioConfiguration(
                displayName: displayName,
                urlString: address
            )
            guard onSave(saved) else {
                throw InternetRadioConfigurationError.channelLimitReached
            }
            validationMessage = nil
            dismiss()
        } catch {
            validationMessage = error.localizedDescription
        }
    }
}
