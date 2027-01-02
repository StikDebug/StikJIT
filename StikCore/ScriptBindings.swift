import JavaScriptCore

enum ScriptBindings {
    static func install(in context: JSContext,
                        pid: @escaping @convention(block) () -> Int,
                        send: @escaping @convention(block) (String?) -> String?,
                        prepare: @escaping @convention(block) (UInt64, UInt64) -> String,
                        hasTXM: @escaping @convention(block) () -> Bool,
                        log: @escaping @convention(block) (JSValue?) -> Void) {
        context.setObject(hasTXM, forKeyedSubscript: "hasTXM" as NSString)
        context.setObject(pid, forKeyedSubscript: "get_pid" as NSString)
        context.setObject(send, forKeyedSubscript: "send_command" as NSString)
        context.setObject(prepare, forKeyedSubscript: "prepare_memory_region" as NSString)
        context.setObject(log, forKeyedSubscript: "log" as NSString)
    }
}
