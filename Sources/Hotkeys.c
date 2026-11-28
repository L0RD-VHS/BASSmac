#include "AudioBridge.h"
#include <Carbon/Carbon.h>
#include <stddef.h>

static EventHandlerRef handler = NULL;
static EventHotKeyRef registered[9] = {0};
static bool held[9] = {0};
static void (*action_callback)(uint32_t) = NULL;
static const OSType signature = 0x4e4d504b; /* NMPK */
static OSStatus hotkey_handler(EventHandlerCallRef next, EventRef event, void *user) {
    (void)next; (void)user;
    EventHotKeyID key;
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key);
    if (status != noErr || key.signature != signature || key.id == 0 || key.id >= 9 || !action_callback) return eventNotHandledErr;
    if (GetEventKind(event) == kEventHotKeyReleased) { held[key.id] = false; return noErr; }
    if (!held[key.id] || key.id >= 5) action_callback(key.id);
    held[key.id] = true;
    return noErr;
}
bool np_hotkeys_init(void (*callback)(uint32_t)) {
    action_callback = callback;
    if (handler) return true;
    EventTypeSpec events[] = {{kEventClassKeyboard, kEventHotKeyPressed}, {kEventClassKeyboard, kEventHotKeyReleased}};
    return InstallEventHandler(GetApplicationEventTarget(), hotkey_handler, 2, events, NULL, &handler) == noErr;
}
int np_hotkey_register(uint32_t id, uint32_t key, uint32_t modifiers) {
    if (!handler || id == 0 || id >= 9) return paramErr;
    EventHotKeyID identifier = {signature, id};
    return RegisterEventHotKey(key, modifiers, identifier, GetApplicationEventTarget(), 0, &registered[id]);
}
void np_hotkeys_clear(void) {
    for (int i = 1; i < 9; i++) { if (registered[i]) { UnregisterEventHotKey(registered[i]); registered[i] = NULL; } held[i] = false; }
}
void np_hotkeys_shutdown(void) {
    np_hotkeys_clear();
    if (handler) { RemoveEventHandler(handler); handler = NULL; }
    action_callback = NULL;
}
