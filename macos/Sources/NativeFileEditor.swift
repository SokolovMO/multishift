import AppKit
import SwiftUI
import AVKit

private struct EditorMark: Equatable {
    var kind: String
    var points: [CGPoint]
    var color: String
    var width: Double
    var text: String
}

private enum CropDragMode: Equatable {
    case none, newSelection, move
    case topLeft, topRight, bottomLeft, bottomRight
    case left, right, top, bottom
}

private struct EditorDraft: Equatable {
    var brightness = 1.0, contrast = 1.0, saturation = 1.0, warmth = 0.0, sharpness = 1.0
    var rotation = 0
    var flipH = false, flipV = false, grayscale = false, auto = false
    var quality = 72.0, targetKB = 500.0
    var targetSize = false
    var toWebP = false
    var maxSide = 0
    var pdfDPI = 150
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var cropRatio = 0.0
    var resizeMode = "pct", resizeValue = 50.0, width = 1920.0, height = 1080.0
    var proportions = true
    var background = "soft", padding = 0.12, radius = 24.0, shadow = 0.35, angle = 135.0, aspect = "Auto"
    var metadataMode = "strip"
    var redactMode = "black"
    var marks: [EditorMark] = []
    var start = 0.0, end = 0.0, speed = 1.0, gain = 0.0, fadeIn = 0.0, fadeOut = 0.0
    var normalize = false, mono = false, mute = false, fastCut = false, hevc = false
    var kbps = 128, mediaHeight = 0, preset = "Balanced"
}

private struct CheckerboardBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 10
            let light = scheme == .dark ? Color(white: 0.16) : Color(white: 0.94)
            let dark = scheme == .dark ? Color(white: 0.12) : Color(white: 0.87)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(light))
            var path = Path()
            let cols = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            for r in 0..<rows {
                for c in 0..<cols where (r + c).isMultiple(of: 2) {
                    path.addRect(CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile))
                }
            }
            context.fill(path, with: .color(dark))
        }
    }
}

struct NativeFileEditor: View {
    @ObservedObject var model: AppModel
    let files: [URL]
    let action: ActionItem
    var totalFileCount: Int = 0
    let close: () -> Void
    @State private var draft = EditorDraft()
    @State private var original: NSImage?
    @State private var rendered: NSImage?
    @State private var sourceWidth = 1
    @State private var sourceHeight = 1
    @State private var loadedDimensions = false
    @State private var metadata: [String: String] = [:]
    @State private var summary: [String: String] = [:]
    @State private var status = ""
    @State private var error: String?
    @State private var busy = false
    @State private var rendering = false
    @State private var compare = false
    @State private var renderWork: DispatchWorkItem?
    @State private var revision = 0
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var markKind = "arrow"
    @State private var markText = ""
    @State private var markColor = Color.red
    @State private var markWidth = 4.0
    @State private var redoMarks: [EditorMark] = []
    @State private var gesturePoints: [CGPoint] = []
    @State private var cropDragMode: CropDragMode = .none
    @State private var cropDragOrigin: CGRect = .zero
    @State private var duration = 0.0
    @State private var player: AVPlayer?
    @State private var sourceScope = false
    @State private var saved = false
    @State private var operationID: UUID?
    @State private var sampleURL: URL?
    @State private var fitPreview = true
    @State private var showCompactTools = false

    private var tool: String { action.id.replacingOccurrences(of: "tool:", with: "") }
    private var media: Bool { files.first.map(ExtendedFormats.isMedia) ?? false }
    private var audio: Bool { files.first.map { ExtendedFormats.audio.contains($0.pathExtension.lowercased()) } ?? false }
    private var image: Bool { files.first.map(ExtendedFormats.isImage) ?? false }
    private var pdf: Bool { files.first?.pathExtension.lowercased() == "pdf" }
    private var ru: Bool { model.language == "ru" }
    private func t(_ ru: String, _ en: String) -> String { self.ru ? ru : en }
    private var pixelWidth: Int { tool == "Crop" && draft.rotation % 180 != 0 ? sourceHeight : sourceWidth }
    private var pixelHeight: Int { tool == "Crop" && draft.rotation % 180 != 0 ? sourceWidth : sourceHeight }
    private var supportsLiveRender: Bool {
        if image { return !["Metadata", "Protect"].contains(tool) }
        if pdf { return ["Compress", "Rotate"].contains(tool) }
        return false
    }
    private var canSave: Bool {
        if busy { return false }
        if !media && original == nil { return false }
        if media && original == nil && player == nil && duration <= 0 { return false }
        if tool == "Protect" { return password.count >= 4 && password == confirmPassword }
        if tool == "Annotate" || tool == "Redact" { return !draft.marks.isEmpty }
        if tool == "Metadata" { return !metadata.isEmpty }
        if tool == "Trim" { return duration > 0 && draft.end > draft.start && draft.start >= 0 && draft.end <= duration + 0.05 }
        return true
    }

    private var computedResizeDimensions: (Int, Int) {
        let w = max(1, sourceWidth), h = max(1, sourceHeight)
        switch draft.resizeMode {
        case "pct":
            let k = max(0.01, draft.resizeValue / 100.0)
            return (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
        case "long":
            let target = max(1.0, draft.resizeValue)
            let k = target / Double(max(w, h))
            return (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
        default:
            let tw = max(1, Int(draft.width.rounded())), th = max(1, Int(draft.height.rounded()))
            if draft.proportions {
                let k = min(Double(tw) / Double(w), Double(th) / Double(h))
                return (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
            }
            return (tw, th)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                AppMark(size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title.lowercased()).font(.system(size: 20, weight: .semibold)).tracking(-0.4).foregroundStyle(Mono.ink)
                    Text(files.first?.lastPathComponent ?? "").font(.system(size: 12)).foregroundStyle(Mono.secondary)
                        .lineLimit(1).truncationMode(.middle).help(files.first?.path ?? "")
                }
                Spacer()
                if files.count > 1 {
                    Text(t("файлов: \(files.count)", "files: \(files.count)"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Mono.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Mono.inset, in: Capsule())
                } else if totalFileCount > 1 {
                    Text(t("редактируется первый из \(totalFileCount) файлов", "editing first of \(totalFileCount) files"))
                        .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                }
            }.padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            GeometryReader { area in
                if area.size.width >= 840 {
                    HSplitView {
                        preview.frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                        inspector.frame(minWidth: 310, idealWidth: 330, maxWidth: 370)
                    }
                } else if media || area.size.height < 270 {
                    VStack(spacing: 0) {
                        Picker(t("раздел редактора", "editor pane"), selection: $showCompactTools) {
                            Text(t("предпросмотр", "preview")).tag(false)
                            Text(t("инструменты", "tools")).tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300).padding(.vertical, 8)
                        Divider()
                        if showCompactTools { inspector } else { preview }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        preview.frame(height: area.size.height * 0.52)
                        Divider()
                        inspector
                    }
                }
            }
            Divider()
            if let error {
                let message = Text(error).font(.system(size: 12)).foregroundStyle(Mono.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .vertical) {
                    message
                    ScrollView { message }
                }
                    .frame(maxHeight: 72)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Mono.inset, in: RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.sm))
                    .padding(.horizontal, 16).padding(.top, 8)
                    .textSelection(.enabled)
            }
            if saved, let operationID, let operation = model.operation(id: operationID) {
                OperationFeedbackStrip(model: model, operation: operation).padding(.horizontal, 16).padding(.top, 8)
            }
            HStack(spacing: 10) {
                if busy || rendering {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(busy ? t("обработка файла", "processing file") : t("обновление предпросмотра", "updating preview"))
                }
                Text(statusMessage).font(.system(size: 12)).foregroundStyle(Mono.secondary).lineLimit(2).help(statusMessage)
                Spacer()
                if busy, let operationID {
                    Button(model.text("Stop")) { model.cancelOperation(id: operationID) }
                        .buttonStyle(MonoButtonStyle())
                        .keyboardShortcut(".", modifiers: .command)
                        .help(t("остановить обработку в этом окне", "stop processing in this window"))
                } else {
                    Button(saved ? model.text("Close") : model.text("Cancel"), action: close)
                        .buttonStyle(MonoButtonStyle()).keyboardShortcut(.cancelAction).disabled(busy)
                }
                Button(model.text("Save Copy"), action: save)
                    .buttonStyle(MonoButtonStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(!canSave)
            }.fixedSize(horizontal: false, vertical: true).padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Mono.canvas)
        .foregroundStyle(Mono.ink)
        .tint(Color(nsColor: MultiDesign.accent))
        .onAppear(perform: load)
        .onDisappear { renderWork?.cancel(); player?.pause(); if let sampleURL { try? FileManager.default.removeItem(at: sampleURL) }; if sourceScope, let first = files.first { first.stopAccessingSecurityScopedResource() } }
        .onChange(of: draft) { _, _ in scheduleRender() }
        .onChange(of: draft.cropRatio) { _, newRatio in adaptCropToRatio(newRatio) }
        .onChange(of: draft.resizeMode) { oldMode, newMode in adaptResizeDefaults(from: oldMode, to: newMode) }
        .onChange(of: fitPreview) { _, _ in reloadOriginal() }
    }

    private var statusMessage: String {
        if busy { return t("обработка…", "processing…") }
        if let operationID, model.operation(id: operationID)?.status == .cancelled {
            return model.text("Operation cancelled.")
        }
        return status.isEmpty ? t("изменения сохранятся в копии.", "changes will be saved in a copy.") : status
    }

    private var inspector: some View {
        Form { controls }.formStyle(.grouped)
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(t("предпросмотр", "preview")).font(.system(size: 12, weight: .semibold))
                Spacer()
                if (image || (pdf && supportsLiveRender)) && tool != "Crop" && tool != "Metadata" {
                    Toggle(t("оригинал", "original"), isOn: $compare).toggleStyle(.button).controlSize(.small)
                }
                if image || pdf {
                    Picker(t("масштаб", "zoom"), selection: $fitPreview) {
                        Text(t("вписать", "fit")).tag(true)
                        Text("100%").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 130)
                }
                if image { Text("\(pixelWidth) × \(pixelHeight)").font(.system(size: 11)).monospacedDigit().foregroundStyle(Mono.secondary) }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if media, let player {
                VideoPlayer(player: player).frame(maxHeight: .infinity)
                if tool == "Trim" {
                    HStack(spacing: 8) {
                        Button(t("к началу фрагмента", "go to start")) { player.seek(to: CMTime(seconds: draft.start, preferredTimescale: 600)) }
                            .buttonStyle(MonoButtonStyle())
                        Button(t("к концу фрагмента", "go to end")) { player.seek(to: CMTime(seconds: draft.end, preferredTimescale: 600)) }
                            .buttonStyle(MonoButtonStyle())
                    }.padding(8)
                }
            }
            if !media || audio {
                GeometryReader { geometry in
                    let available = CGSize(width: max(1, geometry.size.width - 24), height: max(1, geometry.size.height - 24))
                    let displayed = compare ? original : (rendered ?? original)
                    if let displayed {
                        let ratio = fitPreview ? min(available.width / max(1, displayed.size.width), available.height / max(1, displayed.size.height)) : 1
                        let size = CGSize(width: displayed.size.width * ratio, height: displayed.size.height * ratio)
                        ScrollView([.horizontal, .vertical]) {
                            ZStack {
                                if image { CheckerboardBackdrop() }
                                Image(nsImage: displayed).resizable().interpolation(.high)
                                if tool == "Crop" { cropOverlay(size) }
                                if gesturePoints.count > 1, tool == "Annotate" || tool == "Redact" {
                                    liveMarkOverlay(size)
                                }
                            }
                            .frame(width: size.width, height: size.height)
                            .contentShape(Rectangle())
                            .gesture(canvasGesture(size))
                            .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                        }
                    } else if error == nil {
                        ProgressView().accessibilityLabel(t("загрузка предпросмотра", "loading preview"))
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    }
                }.background(Mono.inset)
            }
        }
    }

    private func cropOverlay(_ size: CGSize) -> some View {
        let rect = CGRect(x: draft.crop.minX * size.width, y: draft.crop.minY * size.height,
                          width: draft.crop.width * size.width, height: draft.crop.height * size.height)
        let handles: [CGPoint] = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
        ]
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }.fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
            // Rule-of-thirds guides
            Path { path in
                for i in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(i) / 3
                    let y = rect.minY + rect.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY)); path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: y)); path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }.stroke(.white.opacity(0.35), lineWidth: 0.75)
            Rectangle().stroke(.white, lineWidth: 1.25)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            ForEach(Array(handles.enumerated()), id: \.offset) { _, point in
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(.black.opacity(0.55), lineWidth: 0.8))
                    .frame(width: 8, height: 8)
                    .position(point)
            }
        }.allowsHitTesting(false)
    }

    @ViewBuilder private func liveMarkOverlay(_ size: CGSize) -> some View {
        let p0 = CGPoint(x: gesturePoints[0].x * size.width, y: gesturePoints[0].y * size.height)
        let pLast = CGPoint(x: gesturePoints.last!.x * size.width, y: gesturePoints.last!.y * size.height)
        let rect = CGRect(x: min(p0.x, pLast.x), y: min(p0.y, pLast.y), width: abs(pLast.x - p0.x), height: abs(pLast.y - p0.y))
        let strokeColor: Color = tool == "Redact" ? .black : markColor
        let lineW = max(1.5, CGFloat(markWidth) * (size.width / max(1, CGFloat(sourceWidth))))
        if tool == "Redact" {
            Rectangle()
                .fill(draft.redactMode == "black" ? Color.black.opacity(0.85) : Color.black.opacity(0.35))
                .overlay(Rectangle().stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .frame(width: max(2, rect.width), height: max(2, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        } else if markKind == "rect" {
            Rectangle().stroke(strokeColor, lineWidth: lineW)
                .frame(width: max(2, rect.width), height: max(2, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        } else if markKind == "ellipse" {
            Ellipse().stroke(strokeColor, lineWidth: lineW)
                .frame(width: max(2, rect.width), height: max(2, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        } else if markKind == "arrow" {
            Path { path in
                path.move(to: p0); path.addLine(to: pLast)
                let theta = atan2(pLast.y - p0.y, pLast.x - p0.x)
                let len = max(10, lineW * 4)
                for offset in [-0.55, 0.55] {
                    let a = theta + .pi + offset
                    path.move(to: pLast)
                    path.addLine(to: CGPoint(x: pLast.x + len * cos(a), y: pLast.y + len * sin(a)))
                }
            }.stroke(strokeColor, style: StrokeStyle(lineWidth: lineW, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
        } else {
            Path { path in
                path.move(to: p0)
                for p in gesturePoints.dropFirst() { path.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height)) }
            }.stroke(markKind == "highlight" ? strokeColor.opacity(0.4) : strokeColor,
                     style: StrokeStyle(lineWidth: markKind == "highlight" ? lineW * 4 : lineW, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var controls: some View {
        if media {
            mediaControls
            Section(t("проверка результата", "result preview")) {
                Button(t("предпросмотр 5 секунд", "preview 5 seconds"), action: renderMedia).disabled(rendering || busy)
                Button(t("воспроизвести оригинал", "play original")) {
                    if let first = files.first { player?.replaceCurrentItem(with: AVPlayerItem(url: first)); player?.play() }
                }
                Text(t("плеер сначала показывает оригинал. предпросмотр применяет настройки к короткому фрагменту. вес медиа — оценка.", "the player initially shows the original. preview applies settings to a short clip. media size is an estimate."))
                    .font(.system(size: 11)).foregroundStyle(Mono.secondary)
            }
        } else {
            switch tool {
            case "Crop": cropControls
            case "Annotate", "Redact": markControls
            case "Edit": adjustmentControls
            case "Compress": compressControls
            case "Resize": resizeControls
            case "Add BG": backgroundControls
            case "Metadata": metadataControls
            case "Rotate": rotatePDFControls
            case "Protect":
                Section(t("защита pdf", "pdf protection")) {
                    SecureField(t("пароль", "password"), text: $password)
                    SecureField(t("повтор пароля", "confirm password"), text: $confirmPassword)
                    Text(t("не менее 4 символов. шифрование aes-256.", "at least 4 characters. aes-256 encryption."))
                        .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                    if !confirmPassword.isEmpty && password != confirmPassword {
                        Text(t("пароли не совпадают", "passwords do not match")).font(.system(size: 11)).foregroundStyle(.red)
                    }
                }
            default: EmptyView()
            }
        }
    }

    private var rotatePDFControls: some View {
        Section(t("поворот страниц", "page rotation")) {
            Picker(t("угол", "angle"), selection: $draft.rotation) {
                Text("90°").tag(90)
                Text("180°").tag(180)
                Text("270°").tag(270)
            }.pickerStyle(.segmented)
            Text(t("поворачивает все страницы документа по часовой стрелке.", "rotates every page in the document clockwise."))
                .font(.system(size: 11)).foregroundStyle(Mono.secondary)
        }
    }

    private var adjustmentControls: some View {
        Group {
            Section(t("коррекция", "adjustments")) {
                Toggle(t("автокоррекция", "auto enhance"), isOn: $draft.auto)
                valueSlider(t("яркость", "brightness"), $draft.brightness, 0.5...1.5)
                valueSlider(t("контраст", "contrast"), $draft.contrast, 0.5...1.5)
                valueSlider(t("насыщенность", "saturation"), $draft.saturation, 0...2)
                valueSlider(t("теплота", "warmth"), $draft.warmth, -1...1)
                valueSlider(t("резкость", "sharpness"), $draft.sharpness, 0...2)
                Toggle(t("чёрно-белое", "black and white"), isOn: $draft.grayscale)
            }
            transformControls
            Section { Button(t("сбросить коррекцию", "reset adjustments")) { draft = EditorDraft() } }
        }
    }

    private var transformControls: some View {
        Section(t("ориентация", "orientation")) {
            Picker(t("поворот", "rotation"), selection: $draft.rotation) {
                ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
            }
            Toggle(t("отразить по горизонтали", "flip horizontally"), isOn: $draft.flipH)
            Toggle(t("отразить по вертикали", "flip vertically"), isOn: $draft.flipV)
        }
    }

    private var cropControls: some View {
        Section(t("область обрезки", "crop region")) {
            Text(t("выделите область, перетаскивайте рамку или потяните за её углы и края.", "drag a region, move the frame, or resize using its corners and edges."))
                .font(.system(size: 11)).foregroundStyle(Mono.secondary)
            Picker(t("пропорции", "aspect ratio"), selection: $draft.cropRatio) {
                Text(t("свободно", "free")).tag(0.0); Text("1:1").tag(1.0); Text("4:3").tag(4.0/3); Text("3:2").tag(1.5); Text("16:9").tag(16.0/9); Text("9:16").tag(9.0/16)
            }
            cropField("x", axis: 0); cropField("y", axis: 1)
            cropField(t("ширина", "width"), axis: 2); cropField(t("высота", "height"), axis: 3)
            Picker(t("поворот", "rotation"), selection: $draft.rotation) { ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) } }
            Button(t("выделить всё", "select all")) { draft.crop = CGRect(x: 0, y: 0, width: 1, height: 1) }
        }
    }

    private func cropField(_ title: String, axis: Int) -> some View {
        let value = Binding<Double>(
            get: { cropPixelValue(axis: axis) },
            set: { setCropPixelValue($0, axis: axis) }
        )
        return TextField(title, value: value, format: .number.precision(.fractionLength(0)))
    }

    private func cropPixelValue(axis: Int) -> Double {
        let r = draft.crop
        switch axis {
        case 0: return Double(r.minX) * Double(pixelWidth)
        case 1: return Double(r.minY) * Double(pixelHeight)
        case 2: return Double(r.width) * Double(pixelWidth)
        default: return Double(r.height) * Double(pixelHeight)
        }
    }

    private func setCropPixelValue(_ value: Double, axis: Int) {
        var r = draft.crop
        let width = CGFloat(pixelWidth)
        let height = CGFloat(pixelHeight)
        let v = max(0, CGFloat(value)) / (axis % 2 == 0 ? width : height)
        switch axis {
        case 0: r.origin.x = min(v, 1 - r.width)
        case 1: r.origin.y = min(v, 1 - r.height)
        case 2: r.size.width = max(1 / width, min(v, 1 - r.minX))
        default: r.size.height = max(1 / height, min(v, 1 - r.minY))
        }
        let ratio = CGFloat(draft.cropRatio)
        if ratio > 0 {
            if axis == 2 { r.size.height = min(1 - r.minY, r.width * width / height / ratio) }
            if axis == 3 { r.size.width = min(1 - r.minX, r.height * height / width * ratio) }
        }
        draft.crop = r
    }

    private func adaptCropToRatio(_ ratio: Double) {
        guard ratio > 0, tool == "Crop" else { return }
        let pw = CGFloat(max(1, pixelWidth)), ph = CGFloat(max(1, pixelHeight))
        let current = draft.crop
        let curW = current.width * pw, curH = current.height * ph
        let r = CGFloat(ratio)
        let newW: CGFloat
        let newH: CGFloat
        if curW / max(1, curH) > r {
            newH = curH
            newW = newH * r
        } else {
            newW = curW
            newH = newW / r
        }
        let normW = min(1, max(1 / pw, newW / pw))
        let normH = min(1, max(1 / ph, newH / ph))
        let x = min(max(0, current.midX - normW / 2), 1 - normW)
        let y = min(max(0, current.midY - normH / 2), 1 - normH)
        draft.crop = CGRect(x: x, y: y, width: normW, height: normH)
    }

    private func adaptResizeDefaults(from oldMode: String, to newMode: String) {
        guard loadedDimensions else { return }
        if newMode == "long" && draft.resizeValue <= 100 {
            draft.resizeValue = Double(min(1920, max(sourceWidth, sourceHeight)))
        } else if newMode == "pct" && draft.resizeValue > 200 {
            draft.resizeValue = 50
        }
    }

    private var markControls: some View {
        Group {
            Section(tool == "Redact" ? t("скрытие данных", "redaction") : t("разметка", "markup")) {
                if tool == "Annotate" {
                    Picker(t("инструмент", "tool"), selection: $markKind) {
                        Text(t("стрелка", "arrow")).tag("arrow"); Text(t("рамка", "rectangle")).tag("rect")
                        Text(t("овал", "ellipse")).tag("ellipse"); Text(t("перо", "pen")).tag("pen")
                        Text(t("маркер", "highlight")).tag("highlight"); Text(t("текст", "text")).tag("text")
                        Text(t("номер шага", "step number")).tag("step")
                    }
                    ColorPicker(t("цвет", "color"), selection: $markColor, supportsOpacity: false)
                    intSlider(t("толщина", "stroke width"), $markWidth, 1...20, suffix: " px")
                    if markKind == "text" {
                        TextField(t("подпись", "label"), text: $markText)
                        if markText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(t("введите текст подписи, затем нажмите на изображение.", "enter label text first, then click on the image."))
                                .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                        }
                    }
                } else {
                    Picker(t("стиль скрытия", "redaction style"), selection: $draft.redactMode) {
                        Text(t("чёрный блок", "black box")).tag("black")
                        Text(t("размытие", "blur")).tag("blur")
                        Text(t("пикселизация", "pixelate")).tag("pixelate")
                    }
                    Text(t("области необратимо впекаются в новую копию. метаданные удаляются.", "regions are permanently burned into a new copy. metadata is removed."))
                        .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                }
                Text(t("нарисуйте на изображении. можно добавить несколько объектов.", "draw on the image. you can add multiple objects."))
                    .font(.system(size: 11)).foregroundStyle(Mono.secondary)
            }
            Section {
                HStack {
                    Button(t("отменить", "undo"), action: undoMark).keyboardShortcut("z", modifiers: .command).disabled(draft.marks.isEmpty)
                    Button(t("повторить", "redo"), action: redoMark).keyboardShortcut("z", modifiers: [.command, .shift]).disabled(redoMarks.isEmpty)
                }
                Text(t("объектов: \(draft.marks.count)", "objects: \(draft.marks.count)")).font(.system(size: 11)).foregroundStyle(Mono.secondary)
            }
        }
    }

    private var compressControls: some View {
        Section(t("сжатие", "compression")) {
            if image {
                Toggle(t("до заданного веса", "target file size"), isOn: $draft.targetSize)
                if draft.targetSize {
                    TextField(t("лимит, кб", "limit, kb"), value: $draft.targetKB, format: .number.precision(.fractionLength(0)))
                    Text(t("создаётся jpeg-копия. при необходимости уменьшается разрешение; прозрачность заменяется белым фоном.", "creates a jpeg copy. resolution may decrease; transparency becomes white."))
                        .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                } else {
                    intSlider(t("качество", "quality"), $draft.quality, 10...95, suffix: "%")
                    Toggle(t("сохранить как webp", "save as webp"), isOn: $draft.toWebP)
                }
                Picker(t("максимальная сторона", "maximum side"), selection: $draft.maxSide) {
                    Text(t("без ограничения", "original size")).tag(0)
                    ForEach([3840, 2560, 1920, 1280, 800], id: \.self) { Text("\($0) px").tag($0) }
                }
            } else if pdf {
                intSlider(t("качество изображений", "image quality"), $draft.quality, 10...95, suffix: "%")
                Picker(t("разрешение изображений", "image resolution"), selection: $draft.pdfDPI) {
                    ForEach([100, 150, 200, 300], id: \.self) { Text("\($0) dpi").tag($0) }
                }
            } else {
                intSlider(t("качество", "quality"), $draft.quality, 10...95, suffix: "%")
            }
            Text(t("предпросмотр показывает фактический результат и итоговый вес.", "preview shows the actual encoded result and file size."))
                .font(.system(size: 11)).foregroundStyle(Mono.secondary)
        }
    }

    private var resizeControls: some View {
        Section(t("размер копии", "copy size")) {
            Picker(t("режим", "mode"), selection: $draft.resizeMode) {
                Text(t("процент", "percent")).tag("pct"); Text(t("длинная сторона", "longest side")).tag("long"); Text(t("точный размер", "exact dimensions")).tag("exact")
            }
            if draft.resizeMode == "exact" {
                TextField(t("ширина, px", "width, px"), value: $draft.width, format: .number.precision(.fractionLength(0)))
                TextField(t("высота, px", "height, px"), value: $draft.height, format: .number.precision(.fractionLength(0)))
                Toggle(t("сохранить пропорции", "keep proportions"), isOn: $draft.proportions)
            } else {
                TextField(draft.resizeMode == "pct" ? "%" : "px", value: $draft.resizeValue, format: .number.precision(.fractionLength(0)))
            }
            if loadedDimensions {
                let dims = computedResizeDimensions
                LabeledContent(t("итоговый размер", "output size")) {
                    Text("\(dims.0) × \(dims.1) px").monospacedDigit().foregroundStyle(Mono.secondary)
                }
            }
        }
    }

    private var backgroundControls: some View {
        Section(t("фон", "background")) {
            Picker(t("оформление", "style"), selection: $draft.background) {
                Text(t("светлый градиент", "light gradient")).tag("soft")
                Text(t("графит", "graphite")).tag("graphite")
                Text(t("белый", "white")).tag("white")
                Text(t("чёрный", "black")).tag("black")
            }
            Picker(t("формат холста", "aspect ratio"), selection: $draft.aspect) {
                Text(t("авто", "auto")).tag("Auto")
                ForEach(["1:1", "4:3", "3:2", "16:9", "9:16", "4:5"], id: \.self) { Text($0).tag($0) }
            }
            percentSlider(t("поля", "padding"), $draft.padding, 0...0.4)
            intSlider(t("скругление", "corner radius"), $draft.radius, 0...100, suffix: " px")
            percentSlider(t("тень", "shadow"), $draft.shadow, 0...1)
            if draft.background == "soft" || draft.background == "graphite" {
                intSlider(t("угол градиента", "gradient angle"), $draft.angle, 0...180, suffix: "°")
            }
        }
    }

    private var metadataControls: some View {
        Group {
            Section(t("метаданные", "metadata")) {
                if metadata.isEmpty { Text(t("метаданные не найдены", "no metadata found")).foregroundStyle(Mono.secondary) }
                ForEach(metadata.keys.sorted(), id: \.self) { key in
                    LabeledContent(key) { Text(metadata[key] ?? "").textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
                if let location = summary["Location"] {
                    Text(t("фото содержит координаты места съёмки.", "this photo contains location coordinates."))
                        .font(.system(size: 11)).foregroundStyle(Mono.secondary)
                    Button(t("открыть на карте", "open map")) {
                        let coordinates = location.components(separatedBy: ", ")
                        if coordinates.count == 2, let url = URL(string: "https://www.openstreetmap.org/?mlat=\(coordinates[0])&mlon=\(coordinates[1])#map=15/\(coordinates[0])/\(coordinates[1])") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if !media && !metadata.isEmpty {
                Section {
                    Picker(t("удалить", "remove"), selection: $draft.metadataMode) {
                        Text(t("все метаданные", "all metadata")).tag("strip")
                        if summary["Location"] != nil || metadata.keys.contains(where: { $0.localizedCaseInsensitiveContains("gps") }) { Text(t("только геопозицию", "location only")).tag("location") }
                    }
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }

    @ViewBuilder private var mediaControls: some View {
        switch tool {
        case "Trim":
            Section(t("фрагмент", "clip range")) {
                LabeledContent(t("длительность", "duration")) {
                    Text(formatTime(duration)).monospacedDigit().foregroundStyle(Mono.secondary)
                }
                LabeledContent(t("выбрано", "selected")) {
                    Text(formatTime(max(0, draft.end - draft.start))).monospacedDigit().foregroundStyle(Mono.secondary)
                }
                TextField(t("начало, с", "start, s"), value: $draft.start, format: .number.precision(.fractionLength(1)))
                Slider(value: Binding(
                    get: { draft.start },
                    set: { draft.start = min($0, max(0, draft.end - 0.1)) }
                ), in: 0...max(0.1, duration))
                TextField(t("конец, с", "end, s"), value: $draft.end, format: .number.precision(.fractionLength(1)))
                Slider(value: Binding(
                    get: { draft.end },
                    set: { draft.end = max($0, min(duration, draft.start + 0.1)) }
                ), in: 0...max(0.1, duration))
                if draft.end <= draft.start {
                    Text(t("конец фрагмента должен быть позже начала.", "end time must be after start time."))
                        .font(.system(size: 11)).foregroundStyle(.red)
                }
                if !audio { Toggle(t("быстро, по ключевым кадрам", "fast cut on keyframes"), isOn: $draft.fastCut) }
            }
        case "Compress":
            Section(t("сжатие медиа", "media compression")) {
                Toggle(t("целевой вес (оценка)", "target size (estimate)"), isOn: $draft.targetSize)
                if draft.targetSize { TextField(t("лимит, кб", "limit, kb"), value: $draft.targetKB, format: .number.precision(.fractionLength(0))) }
                if audio {
                    Picker(t("битрейт", "bitrate"), selection: $draft.kbps) { ForEach([64, 96, 128, 192, 256], id: \.self) { Text("\($0) kbps").tag($0) } }
                    Toggle(t("моно", "mono"), isOn: $draft.mono)
                } else {
                    Picker(t("качество", "quality"), selection: $draft.preset) { Text(t("высокое", "high")).tag("High"); Text(t("сбалансированное", "balanced")).tag("Balanced"); Text(t("компактное", "small")).tag("Small") }
                    mediaResolution
                    Toggle("h.265 / hevc", isOn: $draft.hevc)
                }
            }
        case "Edit":
            Section(t("звук и скорость", "audio and speed")) {
                intSlider(t("громкость", "gain"), $draft.gain, -24...24, suffix: " дБ")
                valueSlider(t("скорость", "speed"), $draft.speed, 0.25...4, suffix: "×")
                Toggle(t("выровнять громкость", "normalize loudness"), isOn: $draft.normalize)
                if audio {
                    Toggle(t("моно", "mono"), isOn: $draft.mono)
                    TextField(t("нарастание, с", "fade in, s"), value: $draft.fadeIn, format: .number.precision(.fractionLength(1)))
                    TextField(t("затухание, с", "fade out, s"), value: $draft.fadeOut, format: .number.precision(.fractionLength(1)))
                } else { Toggle(t("удалить звук", "remove audio"), isOn: $draft.mute) }
            }
            if !audio { transformControls; Section { mediaResolution } }
        case "Metadata": metadataControls
        default: EmptyView()
        }
    }

    private var mediaResolution: some View {
        Picker(t("высота видео", "video height"), selection: $draft.mediaHeight) {
            Text(t("исходная", "original")).tag(0)
            ForEach([2160, 1080, 720, 480], id: \.self) { Text("\($0)p").tag($0) }
        }
    }

    private func valueSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, suffix: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(2))) + suffix)
                    .monospacedDigit().foregroundStyle(Mono.secondary)
            }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }

    private func intSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, suffix: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded()))\(suffix)")
                    .monospacedDigit().foregroundStyle(Mono.secondary)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range)
                .accessibilityLabel(title)
        }
    }

    private func percentSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .monospacedDigit().foregroundStyle(Mono.secondary)
            }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }

    private func hitTestCropHandle(point: CGPoint, size: CGSize) -> CropDragMode {
        let rect = CGRect(x: draft.crop.minX * size.width, y: draft.crop.minY * size.height,
                          width: draft.crop.width * size.width, height: draft.crop.height * size.height)
        let tol: CGFloat = 14
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) <= tol }
        if near(point, CGPoint(x: rect.minX, y: rect.minY)) { return .topLeft }
        if near(point, CGPoint(x: rect.maxX, y: rect.minY)) { return .topRight }
        if near(point, CGPoint(x: rect.minX, y: rect.maxY)) { return .bottomLeft }
        if near(point, CGPoint(x: rect.maxX, y: rect.maxY)) { return .bottomRight }
        if abs(point.x - rect.minX) <= tol && point.y >= rect.minY && point.y <= rect.maxY { return .left }
        if abs(point.x - rect.maxX) <= tol && point.y >= rect.minY && point.y <= rect.maxY { return .right }
        if abs(point.y - rect.minY) <= tol && point.x >= rect.minX && point.x <= rect.maxX { return .top }
        if abs(point.y - rect.maxY) <= tol && point.x >= rect.minX && point.x <= rect.maxX { return .bottom }
        if rect.contains(point) && (draft.crop.width < 0.999 || draft.crop.height < 0.999) { return .move }
        return .newSelection
    }

    private func canvasGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            guard ["Crop", "Annotate", "Redact"].contains(tool) else { return }
            func normalized(_ p: CGPoint) -> CGPoint {
                CGPoint(x: min(1, max(0, p.x / max(1, size.width))), y: min(1, max(0, p.y / max(1, size.height))))
            }
            let start = normalized(value.startLocation), end = normalized(value.location)
            if tool == "Crop" {
                if cropDragMode == .none {
                    cropDragMode = hitTestCropHandle(point: value.startLocation, size: size)
                    cropDragOrigin = draft.crop
                }
                let minW = CGFloat(1) / CGFloat(max(1, pixelWidth))
                let minH = CGFloat(1) / CGFloat(max(1, pixelHeight))
                let dx = end.x - start.x, dy = end.y - start.y
                var r = cropDragOrigin
                switch cropDragMode {
                case .move:
                    r.origin.x = min(max(0, cropDragOrigin.minX + dx), 1 - cropDragOrigin.width)
                    r.origin.y = min(max(0, cropDragOrigin.minY + dy), 1 - cropDragOrigin.height)
                    draft.crop = r
                case .left:
                    let nx = min(max(0, cropDragOrigin.minX + dx), cropDragOrigin.maxX - minW)
                    r.origin.x = nx; r.size.width = cropDragOrigin.maxX - nx
                    applyRatioIfNeeded(&r, anchorRight: true, anchorBottom: false)
                    draft.crop = r
                case .right:
                    r.size.width = min(1 - cropDragOrigin.minX, max(minW, cropDragOrigin.width + dx))
                    applyRatioIfNeeded(&r, anchorRight: false, anchorBottom: false)
                    draft.crop = r
                case .top:
                    let ny = min(max(0, cropDragOrigin.minY + dy), cropDragOrigin.maxY - minH)
                    r.origin.y = ny; r.size.height = cropDragOrigin.maxY - ny
                    applyRatioIfNeeded(&r, anchorRight: false, anchorBottom: true, byHeight: true)
                    draft.crop = r
                case .bottom:
                    r.size.height = min(1 - cropDragOrigin.minY, max(minH, cropDragOrigin.height + dy))
                    applyRatioIfNeeded(&r, anchorRight: false, anchorBottom: false, byHeight: true)
                    draft.crop = r
                case .topLeft:
                    let nx = min(max(0, cropDragOrigin.minX + dx), cropDragOrigin.maxX - minW)
                    let ny = min(max(0, cropDragOrigin.minY + dy), cropDragOrigin.maxY - minH)
                    r = CGRect(x: nx, y: ny, width: cropDragOrigin.maxX - nx, height: cropDragOrigin.maxY - ny)
                    applyRatioIfNeeded(&r, anchorRight: true, anchorBottom: true)
                    draft.crop = r
                case .topRight:
                    let ny = min(max(0, cropDragOrigin.minY + dy), cropDragOrigin.maxY - minH)
                    r = CGRect(x: cropDragOrigin.minX, y: ny, width: min(1 - cropDragOrigin.minX, max(minW, cropDragOrigin.width + dx)), height: cropDragOrigin.maxY - ny)
                    applyRatioIfNeeded(&r, anchorRight: false, anchorBottom: true)
                    draft.crop = r
                case .bottomLeft:
                    let nx = min(max(0, cropDragOrigin.minX + dx), cropDragOrigin.maxX - minW)
                    r = CGRect(x: nx, y: cropDragOrigin.minY, width: cropDragOrigin.maxX - nx, height: min(1 - cropDragOrigin.minY, max(minH, cropDragOrigin.height + dy)))
                    applyRatioIfNeeded(&r, anchorRight: true, anchorBottom: false)
                    draft.crop = r
                case .bottomRight:
                    r.size.width = min(1 - cropDragOrigin.minX, max(minW, cropDragOrigin.width + dx))
                    r.size.height = min(1 - cropDragOrigin.minY, max(minH, cropDragOrigin.height + dy))
                    applyRatioIfNeeded(&r, anchorRight: false, anchorBottom: false)
                    draft.crop = r
                case .newSelection, .none:
                    let x = min(start.x, end.x), y = min(start.y, end.y)
                    var w = max(minW, abs(end.x - start.x)), h = max(minH, abs(end.y - start.y))
                    if draft.cropRatio > 0 {
                        h = w * CGFloat(pixelWidth) / CGFloat(pixelHeight) / CGFloat(draft.cropRatio)
                        if h > 1 - y { h = 1 - y; w = h * CGFloat(pixelHeight) / CGFloat(pixelWidth) * CGFloat(draft.cropRatio) }
                    }
                    draft.crop = CGRect(x: x, y: y, width: min(w, 1 - x), height: min(h, 1 - y))
                }
                return
            }
            if gesturePoints.isEmpty { gesturePoints = [start] }
            if tool == "Annotate" && (markKind == "pen" || markKind == "highlight") { gesturePoints.append(end) } else { gesturePoints = [start, end] }
        }.onEnded { _ in
            cropDragMode = .none
            defer { gesturePoints = [] }
            guard tool == "Annotate" || tool == "Redact", !gesturePoints.isEmpty else { return }
            let color = NSColor(markColor).usingColorSpace(.sRGB) ?? .red
            let hex = String(format: "#%02x%02x%02x", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
            let text = markKind == "step" ? String(draft.marks.filter { $0.kind == "step" }.count + 1) : markText
            if tool == "Annotate" && markKind == "text" && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            draft.marks.append(EditorMark(kind: tool == "Redact" ? "redact" : markKind, points: gesturePoints, color: tool == "Redact" ? "#000000" : hex, width: markWidth, text: text))
            redoMarks = []
        }
    }

    private func applyRatioIfNeeded(_ r: inout CGRect, anchorRight: Bool, anchorBottom: Bool, byHeight: Bool = false) {
        let ratio = CGFloat(draft.cropRatio)
        guard ratio > 0 else { return }
        let pw = CGFloat(max(1, pixelWidth)), ph = CGFloat(max(1, pixelHeight))
        let right = r.maxX, bottom = r.maxY
        if byHeight {
            let targetW = r.height * ph / pw * ratio
            r.size.width = min(anchorRight ? right : 1 - r.minX, targetW)
            if anchorRight { r.origin.x = right - r.width }
        } else {
            let targetH = r.width * pw / ph / ratio
            let maxH = anchorBottom ? bottom : 1 - r.minY
            if targetH <= maxH {
                r.size.height = targetH
                if anchorBottom { r.origin.y = bottom - r.height }
            } else {
                r.size.height = maxH
                if anchorBottom { r.origin.y = bottom - r.height }
                r.size.width = min(anchorRight ? right : 1 - r.minX, r.height * ph / pw * ratio)
                if anchorRight { r.origin.x = right - r.width }
            }
        }
    }

    private func undoMark() { if let item = draft.marks.popLast() { redoMarks.append(item) } }
    private func redoMark() { if let item = redoMarks.popLast() { draft.marks.append(item) } }

    private func backgroundColors() -> [String] {
        switch draft.background {
        case "graphite": return ["#55565A", "#252629"]
        case "white": return ["#FFFFFF"]
        case "black": return ["#111113"]
        default: return ["#E9E9EB", "#BFC0C4"]
        }
    }

    private func parameters() -> [String: Any] {
        var p: [String: Any] = [:]
        if media {
            p = ["start": draft.start, "end": draft.end, "speed": draft.speed, "gain_db": draft.gain,
                 "fade_in": max(0, draft.fadeIn), "fade_out": max(0, draft.fadeOut), "normalize": draft.normalize, "mono": draft.mono,
                 "mute": draft.mute, "fast_cut": draft.fastCut, "rotate": draft.rotation, "flip_h": draft.flipH, "flip_v": draft.flipV,
                 "kbps": draft.kbps, "height": draft.mediaHeight, "preset": draft.preset, "hevc": draft.hevc]
            if draft.targetSize { p["target_bytes"] = max(1024, Int(draft.targetKB * 1000)) }
            return p
        }
        switch tool {
        case "Crop": p = ["x": Int(draft.crop.minX * Double(pixelWidth)), "y": Int(draft.crop.minY * Double(pixelHeight)), "width": max(1, Int(draft.crop.width * Double(pixelWidth))), "height": max(1, Int(draft.crop.height * Double(pixelHeight))), "rotate": draft.rotation]
        case "Edit": p = ["brightness": draft.brightness, "contrast": draft.contrast, "saturation": draft.saturation, "warmth": draft.warmth, "sharpness": draft.sharpness, "rotate": draft.rotation, "flip_h": draft.flipH, "flip_v": draft.flipV, "grayscale": draft.grayscale, "auto": draft.auto]
        case "Compress":
            if pdf {
                p = ["quality": Int(draft.quality), "pdf_dpi": draft.pdfDPI]
            } else {
                p = ["quality": Int(draft.quality), "max_side": draft.maxSide, "to_webp": draft.toWebP]
                if draft.targetSize { p["target_bytes"] = max(1024, Int(draft.targetKB * 1000)) }
            }
        case "Resize": p = ["mode": draft.resizeMode, "value": max(1, Int(draft.resizeValue)), "width": max(1, Int(draft.width)), "height": max(1, Int(draft.height)), "keep_proportions": draft.proportions]
        case "Add BG": p = ["colors": backgroundColors(), "angle": draft.angle, "padding": draft.padding, "radius": Int(draft.radius), "shadow": draft.shadow, "aspect": draft.aspect]
        case "Metadata": p = ["mode": draft.metadataMode]
        case "Protect": p = ["password": password]
        case "Rotate": p = ["degrees": draft.rotation == 0 ? 90 : draft.rotation]
        case "Annotate", "Redact":
            let items: [[String: Any]] = draft.marks.map { mark in
                let points = mark.points.map { [Int($0.x * Double(sourceWidth)), Int($0.y * Double(sourceHeight))] }
                let first = points.first ?? [0, 0], last = points.last ?? first
                let box = mark.kind == "arrow" ? first + last : [min(first[0], last[0]), min(first[1], last[1]), max(first[0], last[0]) + 1, max(first[1], last[1]) + 1]
                return ["kind": mark.kind, "box": box, "points": points, "color": mark.color, "width": Int(mark.width), "text": mark.text]
            }
            p = tool == "Redact" ? ["rects": items.compactMap { $0["box"] as? [Int] }, "mode": draft.redactMode] : ["items": items]
        default: break
        }
        return p
    }

    private func load() {
        guard let url = files.first else { return }
        if tool == "Rotate" && draft.rotation == 0 { draft.rotation = 90 }
        model.preview(url: url) { info, fields, detail in
            metadata = fields; error = detail
            if let info {
                original = NSImage(contentsOf: info.url)
                sourceWidth = info.sourceWidth; sourceHeight = info.sourceHeight
                if !loadedDimensions && sourceWidth > 1 && sourceHeight > 1 {
                    draft.width = Double(sourceWidth)
                    draft.height = Double(sourceHeight)
                    loadedDimensions = true
                }
                try? FileManager.default.removeItem(at: info.url)
                scheduleRender()
            }
        }
        model.inspectCopy(url, request: ["operation": "inspect"]) { response, _ in
            summary = response?["summary"] as? [String: String] ?? [:]
        }
        if media {
            sourceScope = url.startAccessingSecurityScopedResource()
            player = AVPlayer(url: url)
            model.inspectCopy(url, request: ["operation": "media_info"]) { response, detail in
                duration = response?["duration"] as? Double ?? 0; draft.end = duration
                if let detail { error = detail }
            }
        }
    }

    private func reloadOriginal() {
        guard let url = files.first, image || pdf else { return }
        model.preview(url: url, maxSide: fitPreview ? 1800 : 4096) { info, _, detail in
            if let info {
                original = NSImage(contentsOf: info.url)
                try? FileManager.default.removeItem(at: info.url)
                scheduleRender()
            } else { error = detail }
        }
    }

    private func scheduleRender() {
        renderWork?.cancel(); revision += 1
        guard supportsLiveRender, original != nil else { return }
        let work = DispatchWorkItem { render() }; renderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func render() {
        guard !rendering, let url = files.first else { return }
        let currentRevision = revision
        rendering = true
        var p = parameters(), renderAction = action.id
        if tool == "Crop" { p = ["rotate": draft.rotation]; renderAction = "tool:Edit" }
        if (tool == "Annotate" || tool == "Redact") && draft.marks.isEmpty { rendered = nil; rendering = false; return }
        model.inspectCopy(url, request: ["operation": "render", "action": renderAction, "parameters": p, "max_side": fitPreview ? 1800 : 4096]) { response, detail in
            rendering = false
            if let preview = response?["preview"] as? [String: Any], let path = preview["path"] as? String {
                let result = NSImage(contentsOfFile: path)
                try? FileManager.default.removeItem(atPath: path)
                if currentRevision == revision { rendered = result; status = OperationSummary.describe(response?["metrics"] as? [String: Any] ?? [:], language: model.language); error = nil }
            } else if currentRevision == revision { error = detail }
            if currentRevision != revision { render() }
        }
    }

    private func renderMedia() {
        guard let url = files.first else { return }
        rendering = true; error = nil
        model.inspectCopy(url, request: ["operation": "media_render", "action": action.id, "parameters": parameters()]) { response, detail in
            rendering = false
            if let path = response?["media_preview"] as? String {
                if let sampleURL { try? FileManager.default.removeItem(at: sampleURL) }
                sampleURL = URL(fileURLWithPath: path)
                player?.replaceCurrentItem(with: AVPlayerItem(url: sampleURL!)); player?.play()
                if let bytes = response?["estimated_bytes"] as? Int64 { status = t("оценка полного файла: ", "estimated full file: ") + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            } else { error = detail }
        }
    }

    private func save() {
        busy = true; saved = false; error = nil; player?.pause()
        operationID = model.perform(action: action.id, files: files, parameters: parameters()) { outputs in
            busy = false; saved = !outputs.isEmpty
            if outputs.isEmpty {
                let operation = operationID.flatMap { model.operation(id: $0) }
                if operation?.status != .cancelled {
                    error = operation?.failures?.first?.message ?? t("копия не создана. проверьте историю операции.", "no copy was created. check operation history.")
                }
            }
        }
    }
}
