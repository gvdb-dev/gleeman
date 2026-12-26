import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMotion
import SwiftUI
import Vision

// The Now Playing cover in two layers that drift a few points apart as the phone tilts. A switch in Advanced turns it off.

/// The cover with its figure lifted off, kept for the last few books: two full pictures each, about 18 MB.
@MainActor final class CoverLayers {
    static let shared = CoverLayers()
    private var made: [UUID: (background: UIImage, figure: UIImage)?] = [:]
    private var order: [UUID] = []
    private var working: Set<UUID> = []

    func layers(for id: UUID) -> (background: UIImage, figure: UIImage)?? { made[id] }

    func forget(_ id: UUID) {
        made[id] = nil
        order.removeAll { $0 == id }
    }

    func make(for id: UUID, from image: UIImage) async {
        guard made[id] == nil, !working.contains(id), let cg = image.cgImage else { return }
        working.insert(id)
        let result = await Task.detached(priority: .utility) { Self.split(cg) }.value
        made[id] = .some(result.map { (UIImage(cgImage: $0.0, scale: image.scale, orientation: image.imageOrientation), UIImage(cgImage: $0.1, scale: image.scale, orientation: image.imageOrientation)) })
        order.append(id)
        if order.count > 3 { made.removeValue(forKey: order.removeFirst()) }
        working.remove(id)
    }

    /// The background, with the figure's place filled by a blur, and the figure alone. Nothing for a cover
    /// whose figure is very small or fills most of it.
    private nonisolated static func split(_ cg: CGImage) -> (CGImage, CGImage)? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) else { return nil }
        let context = CIContext()
        let cover = CIImage(cgImage: cg)
        var mask = CIImage(cvPixelBuffer: buffer)
        mask = mask.transformed(by: CGAffineTransform(scaleX: cover.extent.width / mask.extent.width, y: cover.extent.height / mask.extent.height))
        let average = CIFilter.areaAverage()
        average.inputImage = mask
        average.extent = mask.extent
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let shade = average.outputImage else { return nil }
        context.render(shade, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let share = Double(pixel[0]) / 255
        guard share > 0.04, share < 0.75 else { return nil }
        let radius = cover.extent.width / 70
        let wider = mask.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": radius]).applyingGaussianBlur(sigma: radius * 0.6).cropped(to: cover.extent)
        let blurred = cover.clampedToExtent().applyingGaussianBlur(sigma: cover.extent.width / 18).cropped(to: cover.extent)
        let background = blurred.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": cover, "inputMaskImage": wider])
        let figure = cover.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": mask]).cropped(to: cover.extent)
        guard let back = context.createCGImage(background, from: cover.extent), let front = context.createCGImage(figure, from: cover.extent) else { return nil }
        return (back, front)
    }
}

/// How far the phone is tilted from where it was held when the cover appeared, from -1 to 1 each way, smoothed.
@MainActor @Observable final class Tilt {
    private(set) var x = 0.0
    private(set) var y = 0.0
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var reference: CMAttitude?

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        reference = nil
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let attitude = data?.attitude else { return }
            let sent = SentAttitude(attitude)
            MainActor.assumeIsolated { self?.moved(sent.attitude) }
        }
    }

    private func moved(_ attitude: CMAttitude) {
        if reference == nil { reference = attitude.copy() as? CMAttitude }
        if let reference { attitude.multiply(byInverseOf: reference) }
        // About 20 degrees of tilt is the full drift. The aim is followed slowly, so a shaky hand does not show.
        let aimX = max(-1, min(1, attitude.roll / 0.35)), aimY = max(-1, min(1, attitude.pitch / 0.35))
        // Lying still, it settles: without this the cover is drawn thirty times a second for a move nobody can see.
        guard abs(aimX - x) > 0.01 || abs(aimY - y) > 0.01 else { return }
        x += (aimX - x) * 0.12
        y += (aimY - y) * 0.12
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

/// Motion arrives on the main queue and is read there only.
private struct SentAttitude: @unchecked Sendable {
    let attitude: CMAttitude
    init(_ attitude: CMAttitude) { self.attitude = attitude }
}

/// The cover, in layers that drift apart with the tilt where it has a figure, or as it is.
struct DepthCover: View {
    let image: UIImage
    let id: UUID
    @State private var tilt = Tilt()
    @State private var layers: (background: UIImage, figure: UIImage)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    /// Points the figure and the background end up apart at the full tilt.
    private let reach = 5.0

    /// Not with the phone locked: a book playing keeps the app running, and the sensor with it.
    private var follows: Bool { layers != nil && !reduceMotion && phase == .active }

    var body: some View {
        ZStack {
            if let layers, !reduceMotion {
                Image(uiImage: layers.background).resizable().scaledToFill()
                    .scaleEffect(1.02).offset(x: -tilt.x * reach * 0.4, y: -tilt.y * reach * 0.4)
                Image(uiImage: layers.figure).resizable().scaledToFill()
                    .scaleEffect(1.02).offset(x: tilt.x * reach * 0.6, y: tilt.y * reach * 0.6)
            } else {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .task(id: id) {
            if case .some(let made) = CoverLayers.shared.layers(for: id) { layers = made; return }
            await CoverLayers.shared.make(for: id, from: image)
            if case .some(let made) = CoverLayers.shared.layers(for: id) {
                withAnimation(.easeInOut(duration: 0.6)) { layers = made }
            }
        }
        .onAppear { if follows { tilt.start() } }
        .onChange(of: follows) { if follows { tilt.start() } else { tilt.stop() } }
        .onDisappear { tilt.stop() }
    }
}
