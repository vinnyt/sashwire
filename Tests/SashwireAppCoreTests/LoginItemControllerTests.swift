import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Sashwire registers itself to open at login once, on its first launch;
// after that only the person changes it, from the menu. Each controller
// built on the same service and memory stands for a launch of the app.
@Suite("Login item controller")
struct LoginItemControllerTests {
    @Test("the first launch registers and remembers it")
    func firstLaunchRegisters() {
        let service = FakeLoginItemService(.disabled)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls == [.register])
        #expect(memory.wasOffered())
    }

    @Test("a first launch with the item missing registers and remembers it")
    func firstLaunchFindsItUnavailable() {
        let service = FakeLoginItemService(.unavailable)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls == [.register])
        #expect(memory.wasOffered())
    }

    // The item outlived the app's defaults, as after a reinstall:
    // registering it again could only fail, and fail on every launch.
    @Test("a first launch with the item already enabled marks it offered without registering")
    func firstLaunchFindsItEnabled() {
        let service = FakeLoginItemService(.enabled)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls.isEmpty)
        #expect(memory.wasOffered())
    }

    // The person turned it off in System Settings: the app leaves that
    // choice to them.
    @Test(
        "a first launch with the item awaiting approval marks it offered without registering"
    )
    func firstLaunchFindsItAwaitingApproval() {
        let service = FakeLoginItemService(.requiresApproval)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls.isEmpty)
        #expect(memory.wasOffered())
    }

    // The person turned it off: the app must leave it off.
    @Test("a later launch doesn't register again, even when the item is off")
    func laterLaunchLeavesItOff() {
        let service = FakeLoginItemService(.disabled)
        let memory = FakeLoginItemMemory()
        memory.markOffered()

        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls.isEmpty)
    }

    @Test("a failed registration isn't remembered, so the next launch tries again")
    func failedRegistrationRetried() {
        let service = FakeLoginItemService(.disabled, refusing: 1)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).launched()
        #expect(!memory.wasOffered())

        LoginItemController(service: service, memory: memory).launched()
        #expect(service.calls == [.register, .register])
        #expect(memory.wasOffered())
    }

    // The menu's checkmark reads `status()`, so it follows each toggle.
    @Test("toggle unregisters an enabled item and registers a disabled one")
    func toggleFlipsTheItem() {
        let service = FakeLoginItemService(.enabled)
        let controller = LoginItemController(service: service, memory: FakeLoginItemMemory())

        controller.toggle()
        #expect(service.calls == [.unregister])
        #expect(controller.status() == .disabled)

        controller.toggle()
        #expect(service.calls == [.unregister, .register])
        #expect(controller.status() == .enabled)
    }

    @Test("toggle opens System Settings when approval is needed")
    func toggleAwaitingApproval() {
        let pending = FakeLoginItemService(.requiresApproval)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: pending, memory: memory).toggle()

        #expect(pending.calls == [.openSystemSettings])
        #expect(!memory.wasOffered())
    }

    // macOS can report the item missing, as after `unregister()`; the
    // menu item stays enabled, so choosing it must be able to turn the
    // item back on.
    @Test("toggle registers an item macOS can't find, and remembers it")
    func toggleRegistersUnavailable() {
        let service = FakeLoginItemService(.unavailable)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).toggle()

        #expect(service.calls == [.register])
        #expect(service.status() == .enabled)
        #expect(memory.wasOffered())
    }

    @Test("a refused registration of an item macOS can't find changes nothing")
    func refusedToggleOfUnavailable() {
        let service = FakeLoginItemService(.unavailable, refusing: 1)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).toggle()

        #expect(service.calls == [.register])
        #expect(service.status() == .unavailable)
        #expect(!memory.wasOffered())
    }

    // The first launch's registration failed, so nothing was offered yet;
    // the person then turns the item on and off. Turning it off sticks.
    @Test("a change made from the menu is remembered, so a later launch leaves it alone")
    func toggleIsRemembered() {
        let service = FakeLoginItemService(.disabled, refusing: 1)
        let memory = FakeLoginItemMemory()
        let controller = LoginItemController(service: service, memory: memory)
        controller.launched()

        controller.toggle()
        controller.toggle()
        LoginItemController(service: service, memory: memory).launched()

        #expect(service.calls == [.register, .register, .unregister])
        #expect(controller.status() == .disabled)
    }

    // As with a refused first registration, the next launch tries again.
    @Test("a change from the menu that macOS refused isn't remembered")
    func refusedToggleForgotten() {
        let service = FakeLoginItemService(.disabled, refusing: 1)
        let memory = FakeLoginItemMemory()

        LoginItemController(service: service, memory: memory).toggle()

        #expect(service.calls == [.register])
        #expect(!memory.wasOffered())
    }
}
