import Foundation
import JavaScriptCore
import QuartzCore

// MARK: - 规则脚本的时间上限（v0.61.1）
//
// 替换规则的 @js:、目录规则的标题处理脚本、在线朗读源的 {{表达式}} 都用 JavaScriptCore 运行。
// 以前没有任何时间限制：一条写错（或故意写成）死循环的规则，会让排版 / 导入 / 朗读所在的线程永远卡住，App 冻死。
// JavaScriptCore 自带「每次执行最多跑多久」的开关（JSContextGroupSetExecutionTimeLimit，WebKit 一直在用，
// 但没写进公开头文件），这里按符号名找到它：超时后脚本被强制终止、当作出错处理（规则保留原文）。
// 找不到这个符号时（理论上不会）退回原来的行为，并靠各调用处「超时一次就停用这条脚本」兜底。
enum ScriptSandbox {
    /// 每次执行脚本最多用的 CPU 时间（秒）
    static let timeLimit: Double = 0.5

    private typealias SetLimitFunction = @convention(c) (OpaquePointer?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void

    private static let setLimit: SetLimitFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetLimitFunction.self)
    }()

    /// 新建一个带时间上限的脚本环境
    static func makeContext() -> JSContext? {
        guard let context = JSContext() else { return nil }
        limit(context)
        return context
    }

    /// 给已有的脚本环境加上时间上限（不传回调：超时直接终止脚本）
    static func limit(_ context: JSContext, seconds: Double = timeLimit) {
        guard let setLimit, let global = context.jsGlobalContextRef else { return }
        setLimit(JSContextGetGroup(global), seconds, nil, nil)
    }

    /// 这次执行是不是因为超时被终止（或跑得接近上限）：调用处据此停用这条脚本，免得每一处匹配都再卡一次
    static func ranOutOfTime(since start: CFTimeInterval) -> Bool {
        CACurrentMediaTime() - start >= timeLimit * 0.8
    }
}
