import Foundation

// One private connection per recording. The field never leaves the service.
@objc(YappyAccessibilityProtocol) protocol AccessibilityProtocol {
  func trust(_ prompt: Bool, reply: @escaping (Bool) -> Void)
  func capture(_ pid: Int32, reply: @escaping (Bool) -> Void)
  func unchanged(reply: @escaping (Bool) -> Void)
  func insert(_ text: String, reply: @escaping (Bool) -> Void)
  func send(_ text: String, reply: @escaping (Bool) -> Void)
}
