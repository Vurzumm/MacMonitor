import SwiftUI
import UniformTypeIdentifiers

struct UploadView: View {
    @State private var reference: UploadImage.Reference?
    @State private var marker: ScreenMarker?
    @State private var card: CGImage?
    @State private var showCard = false
    @State private var report: UploadReview?
    @State private var error: String?
    @State private var job: Task<Void,Never>?
    @State private var preview: UUID?
    @State private var page = 0
    @State private var imagesOnly = false
    private let perPage = 20

    var body: some View {
        GeometryReader { geometry in
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack(spacing:12) {
                    Label("Check outbound requests",systemImage:"arrow.up.doc").font(.headline)
                    Spacer()
                    if job != nil { ProgressView().controlSize(.small) }
                    Button(job == nil ? "Clear" : "Cancel") { reset() }
                        .disabled(job == nil && reference == nil && marker == nil && report == nil && error == nil)
                }
                Panel {
                    Text("Open a local HTTP archive (HAR) from an app or browser, or a single exported request body. Only open files you’re authorized to inspect.")
                    HStack {
                        Button("Open HAR…",systemImage:"doc.badge.arrow.up") { choose(.archive) }.buttonStyle(.borderedProminent)
                        Button("Open request body…") { choose(.body) }
                    }.disabled(job != nil)
                    Text("Live connections stay encrypted. MacMonitor reads the selected file locally. It cannot recover previous requests from traffic counters.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let error {
                    Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let report { results(report) }
                Panel {
                    Text("Check for a particular screenshot").font(.headline)
                    HStack {
                        Text(reference.map { "Reference ready   ·   " + $0.size } ?? "Choose a known screenshot before opening the export.")
                        Spacer()
                        Button(reference == nil ? "Choose reference…" : "Replace…") {choose(.reference)}
                        if reference != nil {
                            Button("Remove") {reference = nil; clearResults()}
                        }
                    }
                    Divider()
                    HStack {
                        Text("Run a controlled screen test").fontWeight(.medium)
                        Spacer()
                        if marker != nil {
                            Button(showCard ? "Hide pattern" : "Show pattern") { showCard.toggle() }
                        }
                        Button(marker == nil ? "Create pattern" : "New pattern") { newMarker() }
                    }
                    Text("Show the pattern on a non-sensitive test screen. Keep this page open, then load an export of that test. A match shows the pattern was in an image. A single-window capture may exclude it.")
                        .foregroundStyle(.secondary)
                    if let card,showCard {
                        Image(decorative:card,scale:1).interpolation(.none)
                            .resizable().aspectRatio(contentMode:.fit).frame(width:252,height:252)
                            .frame(maxWidth:.infinity)
                            .accessibilityLabel("One-time screen test pattern")
                    }
                    if marker != nil {
                        Label("Pattern ready for the next import",systemImage:"qrcode.viewfinder").foregroundStyle(.secondary)
                    }
                    if report != nil { Text("Changing the reference or pattern clears these results. Reopen the file to compare.").font(.caption).foregroundStyle(.secondary) }
                }.disabled(job != nil)
                DisclosureGroup("What counts as evidence?") {
                    VStack(alignment:.leading,spacing:8) {
                        Text("A decoded image might be a photo or an attachment. An exact reference match or a one-time pattern gives stronger evidence. Either could also come from an uploaded file.")
                        Text("Verify the source app and time in the original export. An HTTP status is the response recorded by that file. A standalone body has no process, destination or delivery evidence.")
                        Text("Missing bodies, proprietary encodings, video, streamed messages, encrypted files and transfers through another process can go undetected. The check examines the first image frame.")
                    }.padding(.top,6).foregroundStyle(.secondary)
                }
                Label("No network requests or saved history. Results clear when you leave this page. Source files remain on disk.",systemImage:"lock")
                    .foregroundStyle(.secondary).font(.callout)
            }.padding(.horizontal,22).padding(.bottom,24)
                .frame(width:max(1,geometry.size.width),alignment:.topLeading)
                .fixedSize(horizontal:false,vertical:true)
        }
        }
        .onDisappear {reset()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in preview = nil }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.willCloseNotification)) { event in
            if let window = event.object as? NSWindow,window === (NSApp.delegate as? AppDelegate)?.window { reset() }
        }
    }

    @ViewBuilder private func results(_ review:UploadReview) -> some View {
        let visible = imagesOnly ? review.entries.filter { !$0.images.isEmpty } : review.entries
        Panel {
            HStack {
                Label(review.archive ? "Outgoing data in archive" : "Standalone file",systemImage:"doc.text.magnifyingglass").font(.headline)
                Spacer()
                if review.imageCount > 0 {
                    Toggle("Images only",isOn:Binding(get:{imagesOnly},set:{ imagesOnly = $0; page = 0; preview = nil }))
                        .toggleStyle(.checkbox)
                }
            }
            HStack {
                metric("Bodies read",review.inspected)
                metric("Unavailable",review.missing)
                metric("Images",review.imageCount)
                if reference != nil { metric("Exact matches",review.matches) }
                if marker != nil { metric("Pattern matches",review.markers) }
            }
            if review.matches > 0 || review.markers > 0 {
                Label("Matching image content found. Verify the source app and request in the original export.",systemImage:"checkmark.seal")
                    .foregroundStyle(.teal)
            } else {
                Text(review.imageCount == 0 ? "No supported image decoded. This does not rule out screenshots." :
                    "Images were found. Their screen origin remains unverified.").foregroundStyle(.secondary)
            }
            if review.archive {
                Text("\(review.total) archive entries   ·   \(review.skipped) skipped   ·   Sender identity unverified")
                    .font(.callout).foregroundStyle(.secondary)
            } else { Text("The file alone cannot establish that anything was sent.").foregroundStyle(.secondary) }
            if review.limited || review.missing > 0 {
                Label("Partial coverage. Some data was missing, unsupported or over the review limits.",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        LazyVStack(spacing:12) {
            ForEach(Array(visible.dropFirst(page*perPage).prefix(perPage))) { entry in
                Panel {
                    HStack {
                        Text("#" + entry.number + "   " + entry.method).font(.system(.callout,design:.monospaced))
                        Text(entry.host ?? "Destination unknown").fontWeight(.medium).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        if let status = entry.status { Text("HTTP " + String(status)).monospacedDigit() }
                    }
                    HStack {
                        Text(entry.description).foregroundStyle(.secondary)
                        if entry.limited { Text("Partial").foregroundStyle(.orange) }
                        Spacer()
                        if let date = entry.date { Text(date.formatted(date:.abbreviated,time:.standard)).foregroundStyle(.secondary) }
                    }.font(.callout)
                    ForEach(entry.images) { image in
                        Divider()
                        HStack {
                            VStack(alignment:.leading,spacing:3) {
                                Text("\(image.format)   ·   \(image.width) × \(image.height)   ·   \(image.byteCount) bytes").monospacedDigit()
                                if reference != nil {Text(image.match.rawValue).fontWeight(.medium).foregroundStyle(image.exact ? Color.teal : .secondary)}
                                if image.markerSeen {Label("Current pattern detected",systemImage:"qrcode").foregroundStyle(.teal)}
                            }
                            Spacer()
                            Button(preview == image.id ? "Hide" : "Reveal image") { preview = preview == image.id ? nil : image.id }
                                .disabled(image.preview == nil)
                        }
                        if preview == image.id,let pixels = image.preview {
                            Image(decorative:pixels,scale:1).resizable().scaledToFit().frame(maxWidth:480,maxHeight:320)
                                .accessibilityLabel("Local preview of request image")
                        }
                    }
                }
            }
            if visible.count > perPage {
                HStack {
                    Button("Previous") {page -= 1;preview = nil}.disabled(page == 0)
                    Spacer()
                    Text("Page \(page+1) of \((visible.count+perPage-1)/perPage)")
                    Spacer()
                    Button("Next") {page += 1;preview = nil}.disabled((page+1)*perPage >= visible.count)
                }
            }
        }
    }
    private func metric(_ title:String,_ value:Int) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(value.formatted()).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private enum Kind {case archive,body,reference}
    private func clearResults() {
        report = nil
        error = nil
        preview = nil
        page = 0
        imagesOnly = false
    }
    private func reset() {
        job?.cancel()
        job = nil
        clearResults()
        marker = nil
        reference = nil
        card = nil
        showCard = false
    }
    private func newMarker() {
        clearResults()
        let m = ScreenMarker()
        card = m.image()
        marker = card == nil ? nil : m
        showCard = card != nil
        if card == nil {error = "The test pattern could not be created."}
    }
    @MainActor private func choose(_ kind:Kind) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = kind == .reference ? "Use reference" : "Review locally"
        switch kind {
        case .reference: panel.allowedContentTypes = [.image]
        case .archive: panel.allowedContentTypes = [UTType(filenameExtension:"har") ?? .data,.json]
        case .body: panel.message = "Choose only an exported outgoing request body. The app does not need a packet trace or an account log."
        }
        guard panel.runModal() == .OK,let url = panel.url else {return}
        clearResults()
        showCard = false
        if kind == .reference {reference = nil}
        let ref = reference, code = marker
        job = Task {
            let work = Task.detached(priority:.userInitiated) { () throws -> (UploadImage.Reference?,UploadReview?) in
                let data = try UploadReview.file(url)
                if kind == .reference { return (try UploadImage.Reference(data),nil) }
                let review = try UploadReview(data:data,requireArchive:kind == .archive || url.pathExtension.lowercased() == "har",
                                              reference:ref,marker:code,previews:true)
                return (ref,review)
            }
            do {
                let result = try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled else {return}
                reference = result.0
                report = result.1
                imagesOnly = (result.1?.imageCount ?? 0) > 0
            } catch {
                guard !Task.isCancelled else {return}
                self.error = error.localizedDescription
            }
            job = nil
        }
    }
}
