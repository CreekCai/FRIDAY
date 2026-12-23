#include "capture.h"
#include "paste_sequence.h"
#include <napi/native_api.h>
#include <multimodalinput/oh_input_manager.h>
#include <multimodalinput/oh_key_code.h>
#include <atomic>
#include <utility>
#include <array>
#include <time.h>
#include <string_view>
#include <cmath>

bool IsDesktopCaptureReady(int32_t displayId);

namespace {
// No userdata in the system callback. Never reuse a callback slot in this process.
constexpr size_t limit = 128;
std::atomic<int> states[limit]{};
int active = -1, nextSlot = 0;
bool used = true;
int remaining = 0;
template<size_t I> void receive(Input_InjectionStatus status) { states[I].store(status); }
template<size_t... I> constexpr auto handlers(std::index_sequence<I...>) {
    return std::array<Input_InjectAuthorizeCallback,sizeof...(I)>{receive<I>...};
}
constexpr auto callbacks = handlers(std::make_index_sequence<limit>{});
napi_value num(napi_env env, double n) {
    napi_value v;
    napi_create_double(env,n,&v);
    return v;
}
double now() {
    timespec t{};
    clock_gettime(CLOCK_BOOTTIME,&t);
    return t.tv_sec*1000.0 + t.tv_nsec/1000000.0;
}
int status() {
    Input_InjectionStatus s = UNAUTHORIZED;
    int rc = OH_Input_QueryAuthorizedStatus(&s);
    return rc ? -rc : static_cast<int>(s);
}
// All session changes run on the application's N-API thread. The system only
// writes the authorization/stop flags, one slot per request (no stale reuse).
struct DesktopGrant {
    int display = -1;
    int width = 0;
    int height = 0;
    double expires = 0;
    Input_Hotkey* stopKey = nullptr;
};
DesktopGrant desk;
std::atomic<int> shortcut[limit]{};
template<size_t I> void emergency(Input_Hotkey*) { shortcut[I].store(1); }
template<size_t... I> constexpr auto monitors(std::index_sequence<I...>) {
    return std::array<Input_HotkeyCallback,sizeof...(I)>{emergency<I>...};
}
constexpr auto onStop = monitors(std::make_index_sequence<limit>{});

enum Failure {
    NO_GRANT = -1001, EXPIRED = -1002, INVALID_ACTION = -1003,
    ALLOCATION = -1004, STOPPED = -1005, NO_CAPTURE = -1006, MODIFIER_HELD = -1007
};

void installStop() {
    auto key = OH_Input_CreateHotkey();
    if (!key) { shortcut[active] = ALLOCATION; return; }
    int32_t modifiers[] = {KEYCODE_CTRL_LEFT, KEYCODE_SHIFT_LEFT};
    OH_Input_SetPreKeys(key, modifiers, 2);
    OH_Input_SetFinalKey(key, KEYCODE_Q);
    OH_Input_SetRepeat(key, false);
    const int rc = OH_Input_AddHotkeyMonitor(key, onStop[active]);
    if (rc == INPUT_SUCCESS) {
        desk.stopKey = key;
    } else {
        shortcut[active] = rc > 0 ? -rc : rc;
        OH_Input_DestroyHotkey(&key);
    }
}
void clearDesktop() {
    if (desk.stopKey && active >= 0) {
        OH_Input_RemoveHotkeyMonitor(desk.stopKey, onStop[active]);
        OH_Input_DestroyHotkey(&desk.stopKey);
    }
    desk = {};
}
napi_value desktopStopCode(napi_env env, napi_callback_info) {
    return num(env, active >= 0 && desk.display >= 0 ? shortcut[active].load() : int(NO_GRANT));
}

bool intArg(napi_env env, napi_value value, int& out) {
    double d;
    if (napi_get_value_double(env, value, &d) != napi_ok || !std::isfinite(d) ||
        d < INT32_MIN || d > INT32_MAX || d != std::trunc(d)) return false;
    out = static_cast<int>(d);
    return true;
}
template<size_t N>
bool asciiArg(napi_env env, napi_value value, char (&buf)[N]) {
    size_t bytes = 0, copied = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &bytes) != napi_ok ||
        bytes >= N || napi_get_value_string_utf8(env, value, buf, N, &copied) != napi_ok ||
        bytes != copied) return false;
    for (size_t i=0; i<bytes; ++i) {
        if (buf[i] < 32 || buf[i] > 126) return false;
    }
    return true;
}

int beginRequest(bool isDesktop) {
    if (active >= 0 || nextSlot >= limit) return -1;
    active = nextSlot++;
    states[active] = -1;
    const int rc = OH_Input_RequestInjection(callbacks[active]);
    used = rc != INPUT_SUCCESS || isDesktop;
    remaining = used ? 0 : 3;
    if (rc != INPUT_SUCCESS) active = -1;
    return rc;
}
napi_value request(napi_env e,napi_callback_info) {
    return num(e,beginRequest(false));
}
// The system grant and the per-session executor have different lifetimes.
// During standby there is no display target, hotkey monitor or operation budget.
bool desktopConsent = false;
napi_value prepareInput(napi_env env,napi_callback_info) {
    if (active>=0) return num(env,-1001);
    const int rc=beginRequest(true);
    desktopConsent=rc==INPUT_SUCCESS;
    return num(env,rc);
}
napi_value parkInput(napi_env env,napi_callback_info) {
    clearDesktop();
    remaining=0;
    used=true;
    return num(env,0);
}
napi_value requestDesktop(napi_env env, napi_callback_info info) {
    size_t count = 4;
    napi_value args[4];
    DesktopGrant pending;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 3 ||
        !intArg(env, args[0], pending.display) || pending.display < 0 ||
        !intArg(env, args[1], pending.width) || pending.width <= 0 || pending.width > 65535 ||
        !intArg(env, args[2], pending.height) || pending.height <= 0 || pending.height > 65535) {
        return num(env, INVALID_ACTION);
    }
    // Never open a system dialog from the connected session.
    if (!desktopConsent || active<0 || desk.display>=0 ||
        states[active].load()!=AUTHORIZED || status()!=AUTHORIZED) return num(env,NO_GRANT);
    pending.expires=now()+600000;
    desk=pending;
    shortcut[active].store(0);
    installStop();
    return num(env,INPUT_SUCCESS);
}
napi_value callback(napi_env e,napi_callback_info) { return num(e,active<0?-1:states[active].load()); }
napi_value query(napi_env e,napi_callback_info) { return num(e,status()); }
napi_value cancel(napi_env e,napi_callback_info) {
    clearDesktop();
    remaining = 0;
    used = true;
    active = -1;
    desktopConsent=false;
    OH_Input_CancelInjection();
    return num(e,status());
}
// Local trials consume one grant. A supervised paper session permits up to three actions.
struct Action {
    int mode;
    int x;
    int y;
    int window;
    int display;
    int delta;
    double due;
};

class Report {
public:
    Report(napi_env env, napi_value array, double due) : env(env), array(array), due(due) {}
    bool ready() const {
        if (active < 0 || states[active] != AUTHORIZED || status() != AUTHORIZED) return false;
        double late = now() - due;
        return late >= 0 && late <= 450;
    }
    bool record(double start, int result) {
        double end = now();
        napi_set_element(env, array, index++, num(env, result));
        napi_set_element(env, array, index++, num(env, start - due));
        napi_set_element(env, array, index++, num(env, end - start));
        return result == INPUT_SUCCESS;
    }
private:
    napi_env env;
    napi_value array;
    double due;
    uint32_t index = 0;
};

void pointerAction(const Action& action, Report& report) {
    auto mouse = OH_Input_CreateMouseEvent();
    if (!mouse) return;
    OH_Input_SetMouseEventWindowId(mouse, action.window);
    OH_Input_SetMouseEventDisplayId(mouse, action.display);
    const int button = action.mode == 7 ? MOUSE_BUTTON_RIGHT : MOUSE_BUTTON_LEFT;
    auto emit = [&](int type, int x, int key, float axis = 0) {
        OH_Input_SetMouseEventAction(mouse, type);
        OH_Input_SetMouseEventDisplayX(mouse, x);
        OH_Input_SetMouseEventDisplayY(mouse, action.y);
        OH_Input_SetMouseEventButton(mouse, key);
        if (action.mode == 1) {
            OH_Input_SetMouseEventAxisType(mouse, MOUSE_AXIS_SCROLL_VERTICAL);
            OH_Input_SetMouseEventAxisValue(mouse, axis);
        }
        const bool closing = type == MOUSE_ACTION_BUTTON_UP || type == MOUSE_ACTION_AXIS_END;
        if (closing ? (active < 0 || status() != AUTHORIZED) : !report.ready()) return false;
        double start = now();
        return report.record(start, OH_Input_InjectMouseEvent(mouse));
    };
    auto click = [&]() {
        return emit(MOUSE_ACTION_BUTTON_DOWN, action.x, button) &&
               emit(MOUSE_ACTION_BUTTON_UP, action.x, button);
    };
    if (action.mode == 1) {
        if (emit(MOUSE_ACTION_AXIS_BEGIN, action.x, MOUSE_BUTTON_NONE)) {
            emit(MOUSE_ACTION_AXIS_UPDATE, action.x, MOUSE_BUTTON_NONE, action.delta);
            emit(MOUSE_ACTION_AXIS_END, action.x, MOUSE_BUTTON_NONE);
        }
    } else if (action.mode == 5) {
        emit(MOUSE_ACTION_MOVE, action.x + 32, MOUSE_BUTTON_NONE);
    } else if (action.mode == 8) {
        int x = action.x - 32;
        if (emit(MOUSE_ACTION_BUTTON_DOWN, x, button)) {
            for (int i = 1; i <= 8; ++i) {
                if (!emit(MOUSE_ACTION_MOVE, x + 8, button)) break;
                x += 8;
            }
            emit(MOUSE_ACTION_BUTTON_UP, x, button);
        }
    } else if (click() && action.mode == 6) {
        click();
    }
    OH_Input_DestroyMouseEvent(&mouse);
}

void keyAction(const Action& action, Report& report) {
    int modifier = -1;
    int code = KEYCODE_DPAD_RIGHT;
    switch (action.mode) {
        case 2: case 3: case 4: code = KEYCODE_PASTE; break;
        case 9: break;
        case 10: modifier = KEYCODE_CTRL_LEFT; code = KEYCODE_A; break;
        case 11: modifier = KEYCODE_SHIFT_LEFT; break;
        case 12: code = KEYCODE_MOVE_END; break;
        case 13: code = KEYCODE_A; break;
        default: return;
    }
    auto key = OH_Input_CreateKeyEvent();
    if (!key) return;
    OH_Input_SetKeyEventWindowId(key, action.window);
    OH_Input_SetKeyEventDisplayId(key, action.display);
    auto emit = [&](int value, bool down) {
        if (down ? !report.ready() : (active < 0 || status() != AUTHORIZED)) return false;
        OH_Input_SetKeyEventAction(key, down ? KEY_ACTION_DOWN : KEY_ACTION_UP);
        OH_Input_SetKeyEventKeyCode(key, value);
        double start = now();
        return report.record(start, OH_Input_InjectKeyEvent(key));
    };
    if (modifier < 0 || emit(modifier, true)) {
        if (emit(code, true)) emit(code, false);
        if (modifier >= 0) emit(modifier, false);
    }
    OH_Input_DestroyKeyEvent(&key);
}

napi_value perform(napi_env env, napi_callback_info info) {
    napi_value result, args[8];
    napi_create_array(env, &result);
    size_t count = 8;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok ||
        (count != 7 && count != 8) || used || active < 0) return result;
    bool pilot = false;
    if (count == 8 && napi_get_value_bool(env,args[7],&pilot) != napi_ok) return result;
    if (!pilot && remaining != 3) return result;
    used = --remaining <= 0 || !pilot;
    Action a{};
    int* fields[] = { &a.mode, &a.x, &a.y, &a.window, &a.display, &a.delta };
    for (int i = 0; i < 6; ++i) {
        if (napi_get_value_int32(env, args[i], fields[i]) != napi_ok) return result;
    }
    if (napi_get_value_double(env, args[6], &a.due) != napi_ok || a.mode < 0 ||
        a.mode > 13 || a.x < 33 || a.x > 65500 || a.y < 1 || a.y > 65500 ||
        a.window <= 0 || a.display < 0 || (a.delta != 120 && a.delta != -120)) return result;
    if (pilot && a.mode != 0 && a.mode != 1 && a.mode != 3) return result;
    Report report(env, result, a.due);
    if ((a.mode >= 2 && a.mode <= 4) || a.mode >= 9) keyAction(a, report);
    else pointerAction(a, report);
    return result;
}

// Only a release for a successful press / axis start is allowed during cleanup.
// Never try a new input after the shortcut, capture interruption, or expiry.
int checkDesktop(bool releasing = false) {
    if (active < 0 || desk.display < 0 || states[active].load() != AUTHORIZED) return NO_GRANT;
    const int code = status();
    if (code != AUTHORIZED) return code < 0 ? code : int(NO_GRANT);
    if (releasing) return 0;
    if (!IsDesktopCaptureReady(desk.display)) return NO_CAPTURE;
    if (shortcut[active].load() == 1) return STOPPED;
    if (now() >= desk.expires) return EXPIRED;
    return 0;
}

// Do not combine a generated keystroke or click with a physical modifier.
bool heldModifier() {
    auto state = OH_Input_CreateKeyState();
    if (!state) return true;
    bool held = false;
    for (auto k : {KEYCODE_META_LEFT, KEYCODE_META_RIGHT, KEYCODE_ALT_LEFT, KEYCODE_ALT_RIGHT,
                   KEYCODE_CTRL_LEFT, KEYCODE_CTRL_RIGHT, KEYCODE_SHIFT_LEFT, KEYCODE_SHIFT_RIGHT}) {
        OH_Input_SetKeyCode(state, k);
        OH_Input_SetKeyPressed(state, KEY_DEFAULT);
        if (OH_Input_GetKeyState(state) == INPUT_SUCCESS && OH_Input_GetKeyPressed(state) == KEY_PRESSED) {
            held = true;
            break;
        }
    }
    OH_Input_DestroyKeyState(&state);
    return held;
}

using Name = std::string_view;
struct Chord {
    int key = -1;
    bool ctrl = false;
    bool shift = false;
};
Chord ascii(char c) {
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) {
        int32_t caps = 0;
        const bool upper = c <= 'Z';
        const bool locked = OH_Input_GetFunctionKeyState(KEYCODE_CAPS_LOCK, &caps) == INPUT_SUCCESS && caps == 1;
        return {KEYCODE_A + (c - (upper ? 'A' : 'a')), false, upper != locked};
    }
    if (c == ' ') return {KEYCODE_SPACE};
    constexpr Name digits = "0123456789";
    constexpr Name shifted = ")!@#$%^&*(";
    for (int i=0; i<10; ++i) {
        if (c == digits[i] || c == shifted[i]) return {KEYCODE_0+i, false, c == shifted[i]};
    }
    constexpr struct { char normal; char shifted; int code; } symbols[] = {
        {',','<',KEYCODE_COMMA}, {'.','>',KEYCODE_PERIOD}, {'/','?',KEYCODE_SLASH},
        {';',':',KEYCODE_SEMICOLON}, {'\'','"',KEYCODE_APOSTROPHE}, {'\\','|',KEYCODE_BACKSLASH},
        {'[','{',KEYCODE_LEFT_BRACKET}, {']','}',KEYCODE_RIGHT_BRACKET}, {'-','_',KEYCODE_MINUS},
        {'=','+',KEYCODE_EQUALS}, {'`','~',KEYCODE_GRAVE}
    };
    for (auto item : symbols) {
        if (c == item.normal || c == item.shifted) return {item.code, false, c == item.shifted};
    }
    return {};
}
Chord parseKey(Name action, Name key) {
    if (action == "paste") return key.empty() ? Chord{KEYCODE_V,true} : Chord{};
    if (action == "pasteAlt") return key.empty() ? Chord{KEYCODE_INSERT,false,true} : Chord{};
    if (key.size() == 1) return ascii(key.front());
    if (action != "key") return {};
    if (key == "ctrl+shift+z") return {KEYCODE_Z,true,true};
    if (key.size() == 6 && key.substr(0,5) == "ctrl+" && Name("acxzyfsbiu").find(key.back()) != Name::npos) {
        return {KEYCODE_A+(key.back()-'a'),true};
    }
    const bool ctrl = key.substr(0,5) == "ctrl+";
    if (ctrl) key.remove_prefix(5);
    const bool shift = key.substr(0,6) == "shift+";
    if (shift) key.remove_prefix(6);
    constexpr struct { Name name; int code; } navigation[] = {
        {"up",KEYCODE_DPAD_UP}, {"down",KEYCODE_DPAD_DOWN}, {"left",KEYCODE_DPAD_LEFT},
        {"right",KEYCODE_DPAD_RIGHT}, {"home",KEYCODE_MOVE_HOME}, {"end",KEYCODE_MOVE_END},
        {"pageup",KEYCODE_PAGE_UP}, {"pagedown",KEYCODE_PAGE_DOWN}
    };
    for (auto item : navigation) {
        if (key == item.name) return {item.code,ctrl,shift};
    }
    if (ctrl) return {};
    if (key == "enter") return {KEYCODE_ENTER,false,shift};
    if (key == "tab") return {KEYCODE_TAB,false,shift};
    if (shift) return {};
    if (key == "escape") return {KEYCODE_ESCAPE};
    if (key == "space") return {KEYCODE_SPACE};
    if (key == "backspace") return {KEYCODE_DEL};
    if (key == "delete") return {KEYCODE_FORWARD_DEL};
    return {};
}

int desktopKey(Chord chord) {
    if (chord.key < 0) return INVALID_ACTION;
    auto event = OH_Input_CreateKeyEvent();
    if (!event) return ALLOCATION;
    // The system dispatches to the currently focused window.
    OH_Input_SetKeyEventDisplayId(event, desk.display);
    int keys[3]{};
    int count = 0;
    if (chord.ctrl) keys[count++] = KEYCODE_CTRL_LEFT;
    if (chord.shift) keys[count++] = KEYCODE_SHIFT_LEFT;
    keys[count++] = chord.key;
    auto emit = [&](int code, bool down) -> int {
        const int check = checkDesktop(!down);
        if (check) return check;
        OH_Input_SetKeyEventAction(event, down ? KEY_ACTION_DOWN : KEY_ACTION_UP);
        OH_Input_SetKeyEventKeyCode(event, code);
        return OH_Input_InjectKeyEvent(event);
    };
    if ((chord.ctrl && chord.key == KEYCODE_V) || (chord.shift && chord.key == KEYCODE_INSERT)) {
        // Keep the same permission/stop checks on each DOWN and allow UP
        // during cancellation. Do not split held keys across JS callbacks.
        const int result = sendPaste(keys[0], keys[1], emit, [](int ms) {
            const timespec interval = {0, ms * 1000000L};
            nanosleep(&interval, nullptr);
        });
        OH_Input_DestroyKeyEvent(&event);
        return result;
    }
    int rc = 0, pressed = 0;
    for (; pressed < count; ++pressed) {
        rc = emit(keys[pressed], true);
        if (rc) break;
    }
    while (pressed > 0) {
        const int release = emit(keys[--pressed], false);
        if (!rc) rc = release;
    }
    OH_Input_DestroyKeyEvent(&event);
    return rc;
}

bool onDisplay(int x, int y) {
    return x >= 0 && x < desk.width && y >= 0 && y < desk.height;
}
int desktopPointer(Name action, int x, int y, int x2, int y2, int delta) {
    const bool axis = action == "scroll" || action == "hscroll";
    const bool drag = action == "drag";
    if ((!axis && !drag && action != "click" && action != "right" && action != "double" && action != "move") ||
        !onDisplay(x,y) || (drag && !onDisplay(x2,y2)) ||
        (axis && (!delta || delta < -1200 || delta > 1200))) return INVALID_ACTION;

    auto event = OH_Input_CreateMouseEvent();
    if (!event) return ALLOCATION;
    OH_Input_SetMouseEventDisplayId(event, desk.display);
    auto emit = [&](int type, int px, int py, int button) -> int {
        const int check = checkDesktop(type == MOUSE_ACTION_BUTTON_UP || type == MOUSE_ACTION_AXIS_END);
        if (check) return check;
        OH_Input_SetMouseEventAction(event, type);
        OH_Input_SetMouseEventDisplayX(event, px);
        OH_Input_SetMouseEventDisplayY(event, py);
        OH_Input_SetMouseEventButton(event, button);
        if (axis && type != MOUSE_ACTION_MOVE) {
            OH_Input_SetMouseEventAxisType(event, action == "scroll" ?
                MOUSE_AXIS_SCROLL_VERTICAL : MOUSE_AXIS_SCROLL_HORIZONTAL);
            OH_Input_SetMouseEventAxisValue(event, type == MOUSE_ACTION_AXIS_UPDATE ? delta : 0);
        }
        return OH_Input_InjectMouseEvent(event);
    };
    int rc = emit(MOUSE_ACTION_MOVE, x, y, MOUSE_BUTTON_NONE);
    if (!rc && axis) {
        rc = emit(MOUSE_ACTION_AXIS_BEGIN, x, y, MOUSE_BUTTON_NONE);
        if (!rc) {
            rc = emit(MOUSE_ACTION_AXIS_UPDATE, x, y, MOUSE_BUTTON_NONE);
            const int release = emit(MOUSE_ACTION_AXIS_END, x, y, MOUSE_BUTTON_NONE);
            if (!rc) rc = release;
        }
    } else if (!rc && action != "move") {
        const int button = action == "right" ? MOUSE_BUTTON_RIGHT : MOUSE_BUTTON_LEFT;
        for (int i=0; i<(action == "double" ? 2 : 1) && !rc; ++i) {
            rc = emit(MOUSE_ACTION_BUTTON_DOWN, x, y, button);
            if (rc) break;
            int px=x, py=y;
            if (drag) {
                for (int part=1; part<=8; ++part) {
                    const int nx=x+(x2-x)*part/8, ny=y+(y2-y)*part/8;
                    rc = emit(MOUSE_ACTION_MOVE, nx, ny, button);
                    if (rc) break;
                    px=nx;
                    py=ny;
                }
            }
            const int release = emit(MOUSE_ACTION_BUTTON_UP, px, py, button);
            if (!rc) rc = release;
        }
    }
    OH_Input_DestroyMouseEvent(&event);
    return rc;
}

napi_value desktop(napi_env env, napi_callback_info info) {
    napi_value args[8];
    size_t count = 8;
    char action[12]{}, key[32]{};
    int x, y, x2, y2, delta;
    if (napi_get_cb_info(env,info,&count,args,nullptr,nullptr) != napi_ok || count != 7 ||
        !asciiArg(env,args[0],action) || !intArg(env,args[1],x) || !intArg(env,args[2],y) ||
        !intArg(env,args[3],x2) || !intArg(env,args[4],y2) || !intArg(env,args[5],delta) ||
        !asciiArg(env,args[6],key)) return num(env,INVALID_ACTION);
    const int rc = checkDesktop();
    if (rc) return num(env,rc);
    if (heldModifier()) return num(env,MODIFIER_HELD);
    const Name kind(action);
    if (kind == "key" || kind == "char" || kind == "paste" || kind == "pasteAlt") {
        return num(env,desktopKey(parseKey(kind, key)));
    }
    if (*key) return num(env,INVALID_ACTION);
    return num(env,desktopPointer(kind,x,y,x2,y2,delta));
}

napi_value init(napi_env e,napi_value exports) {
    napi_property_descriptor defs[]={
#define METHOD(f) {#f,nullptr,f,nullptr,nullptr,nullptr,napi_default,nullptr}
        METHOD(request),METHOD(callback),METHOD(query),METHOD(cancel),METHOD(perform),
        METHOD(prepareInput),METHOD(parkInput),METHOD(requestDesktop),METHOD(desktop),METHOD(desktopStopCode)
    };
    if (napi_define_properties(e, exports, sizeof(defs) / sizeof(defs[0]), defs) != napi_ok) return nullptr;
    return RegisterCapture(e, exports) ? exports : nullptr;
}
napi_module mod={1,0,nullptr,init,"probe",nullptr,{0}};
}
extern "C" __attribute__((constructor)) void RegisterProbe() { napi_module_register(&mod); }
