import Carbon

final class HotKey {
    private var token: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: UInt32
    private let action: () -> Void

    init(id: UInt32, action: @escaping () -> Void) {
        self.id = id
        self.action = action
    }
    func install(key: Int, modifiers: Int) -> Bool {
        if token != nil { return true }
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let err = InstallEventHandler(GetApplicationEventTarget(),{ _,event,context in
            var id = EventHotKeyID()
            guard let event, let context, GetEventParameter(event,EventParamName(kEventParamDirectObject),
                  EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr,
                  id.signature == 0x4E534953 else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            guard key.id == id.id else { return OSStatus(eventNotHandledErr) }
            key.action()
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard err == noErr else { return false }
        let registered = RegisterEventHotKey(UInt32(key),UInt32(modifiers),
            EventHotKeyID(signature:0x4E534953,id:id),GetApplicationEventTarget(),0,&token) == noErr
        if !registered { uninstall() }
        return registered
    }
    func uninstall() {
        if let token { UnregisterEventHotKey(token); self.token = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
    deinit { uninstall() }
}
