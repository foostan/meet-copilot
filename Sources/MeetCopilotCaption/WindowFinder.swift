import Foundation
import ScreenCaptureKit
import CoreImage
import CoreMedia
import CoreVideo
import MeetCopilotCore

public struct CapturableWindow: Sendable, Identifiable, Hashable {
    public let id: CGWindowID
    public let title: String
    public let appName: String
    public let bundleID: String

    public var displayName: String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return appName
        }
        return "\(appName) — \(trimmed)"
    }
}

/// Lists capturable Meet windows. Heuristic: Chromium-family browsers
/// (Chrome / Brave / Edge / Arc) with a window title containing "Meet"
/// or "meet.google.com".
@available(macOS 13.0, *)
public enum WindowFinder {
    public static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", // Arc
    ]

    public static func availableMeetWindows() async throws -> [CapturableWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true,
            onScreenWindowsOnly: true
        )
        return content.windows.compactMap(Self.makeCapturable)
            .filter(Self.looksLikeMeet)
    }

    public static func availableBrowserWindows() async throws -> [CapturableWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true,
            onScreenWindowsOnly: true
        )
        return content.windows.compactMap(Self.makeCapturable)
            .filter { chromiumBundleIDs.contains($0.bundleID) }
    }

    public static func find(byID id: CGWindowID) async throws -> SCWindow? {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        return content.windows.first { $0.windowID == id }
    }

    private static func makeCapturable(_ w: SCWindow) -> CapturableWindow? {
        guard let app = w.owningApplication else { return nil }
        return CapturableWindow(
            id: w.windowID,
            title: w.title ?? "",
            appName: app.applicationName,
            bundleID: app.bundleIdentifier
        )
    }

    private static func looksLikeMeet(_ w: CapturableWindow) -> Bool {
        guard chromiumBundleIDs.contains(w.bundleID) else { return false }
        let lower = w.title.lowercased()
        return lower.contains("meet")
            || lower.contains("meet.google.com")
    }

    /// Take a one-shot snapshot of the given window using
    /// ScreenCaptureKit. Critically, this uses the *same*
    /// `SCContentFilter(desktopIndependentWindow:)` as the live OCR
    /// pipeline, so the resulting image's coordinate system matches
    /// what Vision will see — a region selected here can be reused
    /// as a normalized rect for OCR cropping without offset bugs.
    public static func snapshot(windowID: CGWindowID) async throws -> CGImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            return nil
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scConfig = SCStreamConfiguration()
        scConfig.width = max(1, Int(window.frame.width))
        scConfig.height = max(1, Int(window.frame.height))
        scConfig.pixelFormat = kCVPixelFormatType_32BGRA
        scConfig.showsCursor = false
        if #available(macOS 14.0, *) {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: scConfig
            )
        } else {
            // macOS 13 fallback: spin up a one-frame stream. Slower but
            // uses the same filter, so the geometry still matches the
            // live OCR path.
            return try await OneShotSnapshotter.capture(filter: filter, config: scConfig)
        }
    }
}

/// macOS 13 fallback for window snapshots. Starts a `SCStream`, waits
/// for the first frame, converts it to a `CGImage`, and stops.
@available(macOS 13.0, *)
private final class OneShotSnapshotter: NSObject, SCStreamOutput, SCStreamDelegate {
    private let continuation: CheckedContinuation<CGImage?, Error>
    private var stream: SCStream?
    private var delivered = false
    private let context = CIContext()

    init(continuation: CheckedContinuation<CGImage?, Error>) {
        self.continuation = continuation
    }

    static func capture(
        filter: SCContentFilter,
        config: SCStreamConfiguration
    ) async throws -> CGImage? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CGImage?, Error>) in
            let snapper = OneShotSnapshotter(continuation: cont)
            let stream = SCStream(filter: filter, configuration: config, delegate: snapper)
            do {
                try stream.addStreamOutput(snapper, type: .screen, sampleHandlerQueue: .main)
            } catch {
                cont.resume(throwing: error)
                return
            }
            snapper.stream = stream
            Task {
                do {
                    try await stream.startCapture()
                } catch {
                    if !snapper.delivered {
                        snapper.delivered = true
                        cont.resume(throwing: error)
                    }
                }
            }
        }
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, !delivered, sampleBuffer.isValid else { return }
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ci = CIImage(cvPixelBuffer: pixel)
        let cg = context.createCGImage(ci, from: ci.extent)
        delivered = true
        continuation.resume(returning: cg)
        Task { try? await stream.stopCapture() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        if !delivered {
            delivered = true
            continuation.resume(throwing: error)
        }
    }
}
