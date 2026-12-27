import AppKit
import ScreenCaptureKit

// The only allowed target is this process's blank tile. No display fallback,
// camera, audio, image conversion, file writer, or network connection.
private final class Sink: NSObject, SCStreamOutput, SCStreamDelegate {
    var frames = 0
    var stopped = false
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        frames += 1
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.stopped = true }
    }
}
@main @MainActor private struct TileTest {
    static func note(_ message:String) {
        print("TEST \(message)")
        fflush(stdout)
    }
    static func main() {
        let app = NSApplication.shared
        let controller = CommandLine.arguments.contains("--controller")
        let helper = CommandLine.arguments.contains("--helper")
        app.setActivationPolicy(controller || helper ? .accessory : .regular)
        app.finishLaunching()
        let tile = NSWindow(contentRect:NSRect(x:40,y:70,width:240,height:96),styleMask:[.borderless],backing:.buffered,defer:false)
        tile.backgroundColor = .systemIndigo
        tile.isReleasedWhenClosed = false
        tile.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        // The helper's floating tile remains visible as the synthetic source.
        // The normal application window is owned by the controller.
        if helper { tile.level = .floating }
        if !controller { tile.orderFrontRegardless() }
        let status = NSWindow(contentRect:NSRect(x:40,y:180,width:390,height:60),styleMask:[.titled],backing:.buffered,defer:false)
        status.title = "MacMonitor test · local only"
        status.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        let text = NSTextField(labelWithString:"Testing the solid tile below. No content is saved.")
        text.frame = NSRect(x:18,y:16,width:360,height:26)
        status.contentView?.addSubview(text)
        status.isReleasedWhenClosed = false
        if !helper { status.orderFrontRegardless() }
        if controller {
            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                note("controller window visible \(status.isVisible), on screen \(status.occlusionState.contains(.visible))")
            }
            let child = Process()
            child.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("ScreenTileHelper")
            child.arguments = ["--helper"]
            do { try child.run() } catch { note("Could not launch child"); exit(2) }
            DispatchQueue.main.asyncAfter(deadline:.now()+5) { status.close(); note("controller window closed") }
            DispatchQueue.main.asyncAfter(deadline:.now()+8) { note("controller exiting"); exit(0) }
            app.run()
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+35) { note("Timeout"); exit(3) }
        Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds:1_500_000_000)
                let allowed = try await SCShareableContent.currentProcess
                guard let window = allowed.windows.first(where:{
                    $0.windowID == CGWindowID(tile.windowNumber) &&
                    $0.owningApplication?.processID == getpid()
                }) else {
                    note("This OS did not offer the test tile for self capture")
                    exit(2)
                }
                let config = SCStreamConfiguration()
                config.width = 128
                config.height = 64
                config.showsCursor = false
                config.capturesAudio = false
                config.captureMicrophone = false
                config.minimumFrameInterval = CMTime(value:1,timescale:3)
                let sink = Sink()
                let stream = SCStream(filter:SCContentFilter(desktopIndependentWindow:window),configuration:config,delegate:sink)
                try stream.addStreamOutput(sink,type:.screen,sampleHandlerQueue:.main)
                try await stream.startCapture()
                note("own-window stream started, PID \(getpid())")
                for step in 1...(helper ? 21 : 12) {
                    try await Task.sleep(nanoseconds:1_000_000_000)
                    if step == 5 && !helper {
                        status.close()
                        tile.orderOut(nil)
                        note("main window closed, source tile offscreen")
                    }
                    tile.backgroundColor = step % 2 == 0 ? .systemBlue : .systemIndigo
                    if [3,7,11,16,20].contains(step) {
                        var active = !sink.stopped
                        if #available(macOS 27.0,*) {active = stream.isCapturing}
                        note("second \(step), active \(active), callbacks \(sink.frames)")
                    }
                }
                if !sink.stopped {try await stream.stopCapture()}
                note("stopped, callbacks \(sink.frames)")
                try await Task.sleep(nanoseconds:1_000_000_000)
                exit(sink.frames > 0 ? 0:2)
            } catch {
                note("Self capture unavailable \((error as NSError).domain) \((error as NSError).code)")
                exit(2)
            }
        }
        app.run()
    }
}
