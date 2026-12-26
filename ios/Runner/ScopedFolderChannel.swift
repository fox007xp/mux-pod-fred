import Flutter
import UIKit

/// `mux.pod/scoped_folder` MethodChannel 的实现。
///
/// 向 Flutter 侧提供 iOS 的「安全作用域文件夹」操作。
/// Flutter 标准库没有把「文件夹选择 + 作用域访问开始/结束」合在一起做的 API，
/// 所以在原生侧用 `UIDocumentPickerViewController` 选择文件夹，并实现
/// 对所选文件夹的安全作用域访问的开始/结束。
///
/// 提供的方法:
/// - `pickFolder`: 显示文件夹选择对话框。选中时
///   把 `URL.bookmarkData(options: .minimalBookmark)` 做 base64 编码后返回。
///   取消时返回 nil，书签生成失败时返回 FlutterError。
/// - `startScope`(bookmark): 解码 base64 书签 → 用 `URL(resolvingBookmarkData:)`
///   转成 URL → 用 `startAccessingSecurityScopedResource()` 开始访问 → 返回文件夹的
///   文件路径。书签非法、stale、访问开始失败都返回 FlutterError。
/// - `stopScope`: 用
///   `stopAccessingSecurityScopedResource()` 结束 `startScope` 开始的访问。
///
/// - Note: 本文件在 Linux 环境下无法做编译验证。API 按 iOS 15
///   （deployment target 15.0）编写，建议在真机/Xcode 构建上确认。
///   （自查）
final class ScopedFolderChannel: NSObject, UIDocumentPickerDelegate {
  private let viewController: UIViewController
  private var pickResult: FlutterResult?
  private var activeScopeURL: URL?

  /// 创建通道并注册方法处理器。
  init(channel: FlutterMethodChannel, viewController: UIViewController) {
    self.viewController = viewController
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  // MARK: - Method handling

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickFolder":
      pickFolder(result: result)
    case "startScope":
      guard let bookmark = call.arguments as? String, !bookmark.isEmpty else {
        result(FlutterError(
          code: "invalid_arguments",
          message: "bookmark (base64) is required",
          details: nil
        ))
        return
      }
      startScope(bookmark: bookmark, result: result)
    case "stopScope":
      stopScope()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - pickFolder

  private func pickFolder(result: @escaping FlutterResult) {
    guard pickResult == nil else {
      result(FlutterError(
        code: "busy",
        message: "folder picker is already active",
        details: nil
      ))
      return
    }
    pickResult = result

    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [.folder],
      asCopy: false
    )
    picker.delegate = self
    picker.allowsMultipleSelection = false
    viewController.present(picker, animated: true)
  }

  // MARK: - UIDocumentPickerDelegate

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    let result = pickResult
    pickResult = nil
    guard let url = urls.first else {
      result?(nil)
      return
    }

    // 为了生成书签，暂时开始作用域访问。
    let didStart = url.startAccessingSecurityScopedResource()
    var bookmark: Data?
    if didStart {
      bookmark = try? url.bookmarkData(options: .minimalBookmark)
      url.stopAccessingSecurityScopedResource()
    }

    if let data = bookmark {
      result?(data.base64EncodedString())
    } else {
      result?(FlutterError(
        code: "bookmark_failed",
        message: "could not create security-scoped bookmark",
        details: nil
      ))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = pickResult
    pickResult = nil
    result?(nil)
  }

  // MARK: - startScope / stopScope

  private func startScope(bookmark: String, result: @escaping FlutterResult) {
    // 先关闭已激活的作用域再开始（防止重复开始）。
    stopScope()

    guard let data = Data(base64Encoded: bookmark) else {
      result(FlutterError(
        code: "invalid_bookmark",
        message: "base64 decode failed",
        details: nil
      ))
      return
    }

    var isStale = false
    guard let url = try? URL(
      resolvingBookmarkData: data,
      bookmarkDataIsStale: &isStale
    ) else {
      result(FlutterError(
        code: "resolve_failed",
        message: "could not resolve bookmark",
        details: nil
      ))
      return
    }

    guard url.startAccessingSecurityScopedResource() else {
      result(FlutterError(
        code: "scope_failed",
        message: "could not start security-scoped access",
        details: nil
      ))
      return
    }

    if isStale {
      // stale 书签需要重新选择（以错误返回）。关闭已开始的访问。
      url.stopAccessingSecurityScopedResource()
      result(FlutterError(
        code: "stale_bookmark",
        message: "bookmark is stale; please pick the folder again",
        details: nil
      ))
      return
    }

    activeScopeURL = url
    result(url.path)
  }

  private func stopScope() {
    if let url = activeScopeURL {
      url.stopAccessingSecurityScopedResource()
      activeScopeURL = nil
    }
  }
}
