import Foundation
import HTTPTypes
import NIOCore
import NIOHTTP1
import NIOHTTPTypes
import NIOHTTPTypesHTTP1
import NIOPosix
import NIOResumableUpload

let HOST = "127.0.0.1"
let PORT = 8080

@available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *)
final class UploadServerHandler: ChannelDuplexHandler {
    typealias InboundIn = HTTPRequestPart
    typealias OutboundIn = Never
    typealias OutboundOut = HTTPResponsePart

    let uploadDirectory: URL
    var fileHandle: FileHandle? = nil

    init() {
        self.uploadDirectory = URL(fileURLWithPath: "uploads", isDirectory: true).standardized
        try? FileManager.default.createDirectory(at: self.uploadDirectory, withIntermediateDirectories: true)
        print("Upload directory created at \(self.uploadDirectory.path)")
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch self.unwrapInboundIn(data) {
        case .head(let request):
            print("Received request head: \(request)")
            switch request.method {
            case .post, .put:
                let fileName = UUID().uuidString
                let url = self.uploadDirectory.appendingPathComponent(fileName, isDirectory: false).standardized
                print("Generated file path: \(url.path)")
                if url.path.hasPrefix(self.uploadDirectory.path) {
                    _ = FileManager.default.createFile(atPath: url.path, contents: nil)
                    self.fileHandle = try? FileHandle(forWritingTo: url)
                    print("Creating file at \(url.path)")
                }
                if self.fileHandle == nil {
                    print("Failed to create file handle")
                    let response = HTTPResponse(status: .badRequest)
                    self.write(context: context, data: self.wrapOutboundOut(.head(response)), promise: nil)
                    self.write(context: context, data: self.wrapOutboundOut(.end(nil)), promise: nil)
                    self.flush(context: context)
                }
            default:
                print("Request method not implemented: \(request.method)")
                let response = HTTPResponse(status: .notImplemented)
                self.write(context: context, data: self.wrapOutboundOut(.head(response)), promise: nil)
                self.write(context: context, data: self.wrapOutboundOut(.end(nil)), promise: nil)
                self.flush(context: context)
            }
        case .body(let body):
            do {
                print("Received body data: \(body)")
                try body.withUnsafeReadableBytes { buffer in
                    try fileHandle?.write(contentsOf: buffer)
                }
            } catch {
                print("Failed to write data to file: \(error)")
                exit(1)
            }
        case .end:
            if let fileHandle = self.fileHandle {
                do {
                    try fileHandle.close()
                    print("File closed successfully")
                    let response = HTTPResponse(status: .created)
                    self.write(context: context, data: self.wrapOutboundOut(.head(response)), promise: nil)
                    self.write(context: context, data: self.wrapOutboundOut(.end(nil)), promise: nil)
                    self.flush(context: context)
                } catch {
                    print("Failed to close file handle: \(error)")
                    let response = HTTPResponse(status: .internalServerError)
                    self.write(context: context, data: self.wrapOutboundOut(.head(response)), promise: nil)
                    self.write(context: context, data: self.wrapOutboundOut(.end(nil)), promise: nil)
                    self.flush(context: context)
                }
            }
        }
    }
}

if #available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *) {
    let uploadContext = HTTPResumableUploadContext(origin: "http://\(HOST):\(PORT)")
    print("Upload context created with origin http://\(HOST):\(PORT)")

    let group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)
    let server = try ServerBootstrap(group: group).childChannelInitializer { channel in
        channel.pipeline.configureHTTPServerPipeline().flatMap {
            channel.pipeline.addHandlers([
                HTTP1ToHTTPServerCodec(secure: false),
                HTTPResumableUploadHandler(
                    context: uploadContext,
                    handlers: [
                        UploadServerHandler()
                    ]
                ),
            ])
        }
    }
    .bind(host: HOST, port: PORT)
    .wait()

    print("Server listening on \(HOST):\(PORT)")
    try server.closeFuture.wait()
} else {
    print("Unsupported OS")
    exit(1)
}
