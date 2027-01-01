// A small stand-in for REAPER on Windows and Linux: loads the extension, offers the API it needs and plays a scenario.
// Usage: host <extension> <view.tsv> <output folder>. See run.sh.
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <string>
#include <map>
#include <vector>
#include <functional>
#include <algorithm>
#include <atomic>
#include <thread>
#ifdef _WIN32
  #include <windows.h>
  #include <commctrl.h>
  #include <windowsx.h>
#else
  #include <cstddef>
  #include "../WDL/swell/swell.h"
  #include <dlfcn.h>
  #include <unistd.h>
  #include <sys/time.h>
#endif
#include "reaper_plugin.h"
typedef std::string str;
static HWND g_main, g_fx, g_plug; static std::map<str, void *> g_api; static std::map<str, str> g_ext;
static std::vector<void (*)()> g_timers; static accelerator_register_t *g_accel; static str g_out, g_view, g_dir; static FILE *g_log; static int g_cmds[8], g_ncmd, g_runs; static bool g_quit;
static bool (*g_hook)(int, int); static void (*g_menu)(const char *, void *, int);
static void logf(const char *f, ...) { va_list a; va_start(a, f); vfprintf(g_log, f, a); va_end(a); fputc('\n', g_log); fflush(g_log); }

static DWORD g_closed;
static const char *GetResourcePath() { return g_dir.c_str(); }
static int AddRemoveReaScript(bool, int, const char *fn, bool) { if (g_closed) logf("  %s after the browser closed", GetTickCount() - g_closed < 200 ? "soon" : "LATE"); g_closed = 0; logf("  script: %s (chain: '%s')", strrchr(fn, '/') ? strrchr(fn, '/') + 1 : fn, g_ext["chain"].c_str()); return 7000; }
static HWND g_browser; static void makeBrowser(); 
static int GetToggleCommandState(int cmd) { return cmd == 40271 ? g_browser && IsWindowVisible(g_browser) : -1; }
static void Main_OnCommand(int cmd, int) { if (cmd == 40271) { if (!g_browser) makeBrowser(); ShowWindow(g_browser, IsWindowVisible(g_browser) ? SW_HIDE : SW_SHOW); return; } g_runs++; if (cmd != 7000) g_hook(cmd, 0); }
static bool AddExtensionsMainMenu() { return true; }
static void ShowConsoleMsg(const char *s) { logf("console: %s", s); }
static const char *GetExtState(const char *, const char *k) { return g_ext[k].c_str(); }
static void SetExtState(const char *, const char *k, const char *v, bool) { g_ext[k] = v; }
static const char *EnumerateSubdirectories(const char *, int i) { return i == 0 ? "Abyss Sound Studio" : NULL; }
static bool file_exists(const char *p) { return strstr(p, "Abyss Sound Studio/Extensions/PluginPicker") != 0; }
static int CountActionShortcuts(KbdSectionInfo *, int c) { return c == g_cmds[0]; }
static bool GetActionShortcutDesc(KbdSectionInfo *, int, int, char *d, int n) { snprintf(d, n, "Ctrl+P"); return true; }
static KbdSectionInfo *SectionFromUniqueID(int) { static KbdSectionInfo s; return &s; }
static void kbd_formatKeyName(ACCEL *a, char *s) { sprintf(s, "%s%s%s%c", a->fVirt & FCONTROL ? "Ctrl+" : "", a->fVirt & FALT ? "Alt+" : "", a->fVirt & FSHIFT ? "Shift+" : "", a->key); }
// a mixer in the top left corner: an FX button, an empty slot, a slot with a plugin, all of track 3
static int spotAt(int x, int y) { return y < 20 || y > 40 || x < 10 || x > 90 || x % 30 < 10 ? 0 : x / 30 + 1; }
static MediaTrack *GetThingFromPoint(int x, int y, char *s, int n)
{
  POINT p = { x, y }; HWND w = WindowFromPoint(p); ScreenToClient(g_main, &p); const int k = w == g_main ? spotAt(p.x, p.y) : 0;
  snprintf(s, n, "%s", k == 1 ? "mcp.fx" : k == 2 ? "mcp.fxlist 2" : k == 3 ? "mcp.fxlist 0 fx:0" : "arrange"); return k ? (MediaTrack *)1 : NULL;
}
static double GetMediaTrackInfo_Value(MediaTrack *, const char *) { return 3; }
#define F(x) if (!strcmp(n, #x)) return (void *)x;
static void *GetFunc(const char *n) { F(GetResourcePath) F(AddRemoveReaScript) F(Main_OnCommand) F(GetToggleCommandState) F(AddExtensionsMainMenu) F(ShowConsoleMsg) F(GetExtState) F(SetExtState) F(EnumerateSubdirectories) F(GetThingFromPoint) F(GetMediaTrackInfo_Value) F(file_exists) F(CountActionShortcuts) F(GetActionShortcutDesc) F(SectionFromUniqueID) F(kbd_formatKeyName) return NULL; }
static int Register(const char *n, void *p)
{
  if (!strncmp(n, "API_", 4)) g_api[n + 4] = p;
  else if (!strcmp(n, "custom_action")) { g_cmds[g_ncmd] = 50000 + g_ncmd; return g_cmds[g_ncmd++]; }
  else if (!strcmp(n, "timer")) g_timers.push_back((void (*)())p);
  else if (!strcmp(n, "-timer")) { for (size_t i = 0; i < g_timers.size(); i++) if ((void *)g_timers[i] == p) g_timers[i] = 0; }
  else if (!strcmp(n, "hookcommand")) *(void **)&g_hook = p;
  else if (!strcmp(n, "hookcustommenu")) *(void **)&g_menu = p;
  else if (strstr(n, "accelerator")) g_accel = (accelerator_register_t *)p;
  return 1;
}
static bool viewOpen() { return ((bool (*)(const char *))g_api["PluginPicker_ViewOpen"])(g_view.c_str()); }
static void viewClose(bool a) { ((void (*)(bool))g_api["PluginPicker_ViewClose"])(a); }
static str event() { return ((const char *(*)())g_api["PluginPicker_ViewEvent"])(); }
static str dbg(const str &c) { return ((const char *(*)(const char *))g_api["PluginPicker_ViewDebug"])(c.c_str()); }
static bool isOpen() { return !dbg("state").empty(); }

static LRESULT WINAPI fxProc(HWND h, UINT m, WPARAM w, LPARAM l) { if (m == WM_COMMAND && LOWORD(w) == 1075) logf("  REAPER's own Add (from the button: %d)", l != 0); return DefWindowProc(h, m, w, l); }
static LRESULT WINAPI browserProc(HWND h, UINT m, WPARAM w, LPARAM l) {
#ifdef _WIN32
  if (m == WM_WINDOWPOSCHANGED && (((WINDOWPOS *)l)->flags & SWP_SHOWWINDOW) || m == WM_PAINT) { const str t = dbg("slots"); static str was; if (t != was || m != WM_PAINT) logf("  %s: %s", m == WM_PAINT ? "drawn" : "shown", t.c_str()); was = t; }
#endif
  if (m == WM_COMMAND && LOWORD(w) == 40235) logf("  the FX browser reads its categories again"); if (m == WM_COMMAND && LOWORD(w) == IDCANCEL) { logf("  the FX browser closes"); ShowWindow(h, SW_HIDE); g_closed = GetTickCount(); return 0; } return DefWindowProc(h, m, w, l); }
static void makeBrowser()                        // as REAPER's: a menu and a search field, OK, Cancel, a tree and a list
{
#ifdef _WIN32
  WNDCLASSA c = {}; c.lpfnWndProc = browserProc; c.lpszClassName = "HostBrowser"; RegisterClassA(&c);
  g_browser = CreateWindowA("HostBrowser", "Browse FX", WS_OVERLAPPEDWINDOW, 100, 100, 400, 300, g_main, NULL, NULL, NULL);
  const char *k[] = { "COMBOBOX", "EDIT", "BUTTON", "BUTTON", "SysTreeView32", "SysListView32" }; const int id[] = { 1139, 1138, 1, 2, 1140, 1141 };
  for (int i = 0; i < 6; i++) CreateWindowA(k[i], "", WS_CHILD | WS_VISIBLE, 5, 5 + i * 30, 80, 25, g_browser, (HMENU)(INT_PTR)id[i], NULL, NULL);
#else
  g_browser = CreateDialogParam(NULL, (const char *)(INT_PTR)0x400001, g_main, (DLGPROC)browserProc, 0); SetWindowText(g_browser, "Browse FX");
  SWELL_MakeSetCurParms(1, 1, 0, 0, g_browser, false, false); SWELL_MakeCombo(1139, 5, 5, 80, 25, 0); SWELL_MakeEditField(1138, 5, 35, 80, 25, 0); SWELL_MakeButton(0, "OK", 1, 5, 65, 80, 25, 0); SWELL_MakeButton(0, "Cancel", 2, 5, 95, 80, 25, 0);
  SWELL_MakeControl("", 1140, "SysTreeView32", 0, 5, 125, 80, 25, 0); SWELL_MakeControl("", 1141, "SysListView32", LVS_REPORT, 5, 155, 80, 25, 0); SWELL_MakeSetCurParms(1, 1, 0, 0, NULL, false, false);
#endif
}
static LRESULT WINAPI mainProc(HWND h, UINT m, WPARAM w, LPARAM l)
{
  if (m == WM_PAINT) {                           // something like an arrange window
    PAINTSTRUCT ps; HDC dc = BeginPaint(h, &ps); RECT r; GetClientRect(h, &r);
    HBRUSH b = CreateSolidBrush(RGB(58, 60, 62)); FillRect(dc, &r, b); DeleteObject(b);
    const COLORREF c[3] = { RGB(170, 90, 60), RGB(70, 130, 160), RGB(120, 150, 80) };
    for (int i = 0; i < 12; i++) { RECT q = { 260 + i * 53 % 200, 60 + i * 56, 260 + i * 53 % 200 + 380, 60 + i * 56 + 48 }; b = CreateSolidBrush(c[i % 3]); FillRect(dc, &q, b); DeleteObject(b); }
    EndPaint(h, &ps); return 0;
  }
  if (getenv("PP_MOUSE") && m >= WM_MOUSEFIRST && m <= WM_MOUSELAST) logf("  mouse %x at %d %d", m, GET_X_LPARAM(l), GET_Y_LPARAM(l));
  if (m == WM_LBUTTONUP) { const int k = spotAt(GET_X_LPARAM(l), GET_Y_LPARAM(l)); if (k == 1 || k == 2) { const DWORD t = GetTickCount(); if (!g_browser) makeBrowser(); ShowWindow(g_browser, SW_SHOW); logf("  REAPER opens the FX browser"); if (getenv("PP_MOUSE")) logf("  took %d ms", (int)(GetTickCount() - t)); } else if (k) logf("  REAPER opens the plugin"); }
  return DefWindowProc(h, m, w, l);
}
static LRESULT WINAPI plugProc(HWND h, UINT m, WPARAM w, LPARAM l)
{
  if (m == WM_PAINT) {
    PAINTSTRUCT ps; HDC dc = BeginPaint(h, &ps); RECT r; GetClientRect(h, &r);
    HBRUSH b = CreateSolidBrush(RGB(230, 140, 40)); FillRect(dc, &r, b); DeleteObject(b);
    RECT q = { 40, 40, 160, 160 }; b = CreateSolidBrush(RGB(30, 30, 30)); FillRect(dc, &q, b); DeleteObject(b);
    EndPaint(h, &ps); return 0;
  }
  return DefWindowProc(h, m, w, l);
}
static void send(UINT msg, WPARAM w, LPARAM l)   // like REAPER's message pump: extensions see keys first
{
  HWND f = GetFocus(); MSG m = { f, msg, w, l };
  const int r = g_accel ? g_accel->translateAccel(&m, g_accel) : 0;
  if (r != 1) SendMessage(f, msg, w, l);
}
static void pump()
{
#ifdef _WIN32
  MSG m; while (PeekMessage(&m, NULL, 0, 0, PM_REMOVE)) {
    if (m.message == WM_KEYDOWN) logf("  key %d", (int)m.wParam);
    if (m.message >= WM_KEYFIRST && m.message <= WM_KEYLAST && g_accel && g_accel->translateAccel(&m, g_accel) == 1) continue;
    TranslateMessage(&m); DispatchMessage(&m);
  }
  MsgWaitForMultipleObjects(0, NULL, FALSE, 5, QS_ALLINPUT);
#else
  SWELL_RunMessageLoop(); usleep(2000);
#endif
}
static void realClick(const char *what, int x, int y, int hold, const char *key = 0)        // with the mouse of the system
{
  logf("%s:", what); const int before = g_runs; SetForegroundWindow(g_main); POINT p = { x, y }; ClientToScreen(g_main, &p);
  auto wait = [](int ms) { const DWORD t = GetTickCount(); DWORD tick = 0; while (GetTickCount() - t < (DWORD)ms) { pump(); if (GetTickCount() - tick > 30) { tick = GetTickCount(); for (size_t i = 0; i < g_timers.size(); i++) if (g_timers[i]) g_timers[i](); } } };
#ifdef _WIN32
  SetCursorPos(p.x, p.y); wait(60); if (key) keybd_event(VK_MENU, 0, 0, 0); mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0); wait(hold); mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0); wait(700); if (key) keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, 0);
#else
  char c[200]; snprintf(c, sizeof(c), "xdotool mousemove %d %d", (int)p.x, (int)p.y); system(c); if (getenv("PP_MOUSE")) { system("xdotool getmouselocation >> /tmp/ml.txt 2>&1"); POINT q; GetCursorPos(&q); HWND w = WindowFromPoint(q); char t[99] = ""; if (w) GetWindowText(w, t, 99); logf("  %s; cursor %d %d over '%s' main=%d", c, (int)q.x, (int)q.y, t, w == g_main); } wait(60); if (key) system("xdotool keydown ctrl"); system("xdotool mousedown 1"); wait(hold); system("xdotool mouseup 1"); wait(700); if (key) system("xdotool keyup ctrl");
#endif
  logf("  picker opened: %d, browser: %s", g_runs - before, g_browser && IsWindowVisible(g_browser) ? "open" : "closed"); if (g_browser) ShowWindow(g_browser, SW_HIDE); g_ext["chain"] = "";
}
static HWND viewWnd() { HWND f = GetForegroundWindow(); return f; }
static void where(const str &n, int &x, int &y) { x = y = -1; sscanf(dbg("where\t" + n).c_str(), "%d %d", &x, &y); }
static HWND overlay()
{
#ifdef _WIN32
  return FindWindowA("PluginPickerView", NULL);
#else
  static HWND r; r = 0; EnumWindows([](HWND h, LPARAM) -> BOOL { char t[64] = ""; GetWindowText(h, t, sizeof(t)); if (!strcmp(t, "Plugin Picker")) { r = h; return FALSE; } return TRUE; }, 0); return r;
#endif
}
static void mouse(UINT msg, int x, int y) { SendMessage(overlay(), msg, msg == WM_LBUTTONDOWN ? MK_LBUTTON : 0, MAKELPARAM(x, y)); }
static void click(const str &n) { int x, y; where(n, x, y); mouse(WM_MOUSEMOVE, x, y); mouse(WM_LBUTTONDOWN, x, y); mouse(WM_LBUTTONUP, x, y); }
static double secs() { return GetTickCount() / 1000.; }

struct Step { double wait; std::function<void()> f; };
static std::vector<Step> g_steps;
static void at(double w, std::function<void()> f) { g_steps.push_back({ w, f }); }
static void scenario()
{
  at(.6, [] { str b = dbg("buttons"); logf("buttons: %s", b.c_str()); });
  at(.1, [] { typedef const char *(*F)(const char *); F f = (F)g_api["PluginPicker_Fonts"]; double t = secs(); str l = f(""); int n = 1; for (char c : l) n += c == '\n';
    logf("fonts: %d in %.0f ms: %.60s", n, (secs() - t) * 1000, l.c_str()); str one = l.substr(0, l.find('\n')); logf("first: %s", f(one.c_str())); logf("missing: '%s'", f("No Such Font")); });
  if (getenv("PP_HOME")) {                                      // another first category: Esc and a second click go back to it
    at(.3, [] { viewOpen(); });
    at(.9, [] { auto f = [] { str s = dbg("state"); size_t i = s.find("filter="); return s.substr(i + 7, s.find(" query=") - i - 7); };
      str a = f(); dbg("filter\tReverb"); str b = f(); dbg("filter\tReverb"); str c = f(); dbg("filter\tReverb"); send(WM_KEYDOWN, VK_ESCAPE, FVIRTKEY); str d = f(); event(); send(WM_KEYDOWN, VK_ESCAPE, FVIRTKEY); str e = event();
      logf("home: opens '%s', click '%s', again '%s', Esc '%s', Esc '%s'", a.c_str(), b.c_str(), c.c_str(), d.c_str(), e.c_str()); dbg("shot\t" + g_out + "/home.png"); viewClose(false); g_quit = true; });
  }
  at(.3, [] { double t = secs(); bool ok = viewOpen(); logf("open: %d in %.0f ms", ok, (secs() - t) * 1000); });
  at(.12, [] { dbg("shot\t" + g_out + "/w0.png"); });
  at(1.5, [] { logf("%s", dbg("state").c_str()); dbg("shot\t" + g_out + "/w1.png"); int x, y; where("Massive", x, y); logf("Massive at %d %d", x, y); mouse(WM_MOUSEMOVE, x, y); });
  at(.9, [] { logf("%s", dbg("state").c_str()); dbg("shot\t" + g_out + "/w2.png"); dbg("bench"); });
  at(2.4, [] { logf("bench: %s", dbg("bench").c_str()); dbg("filter\tall"); });
  at(.6, [] { dbg("wheel\t-120"); dbg("wheel\t-120"); });
  at(.7, [] { logf("wheel down twice: %s", dbg("state").c_str()); dbg("wheel\t-15"); dbg("wheel\t-15"); });
  // the plugin under the cursor lights up again soon after the wheel, not when the last pixel has come to rest
  at(.5, [] { dbg("filter\tall"); }); at(.8, [] { mouse(WM_MOUSEMOVE, 500, 300); dbg("wheel\t-120"); });
  at(.25, [] { int x, y; where("Massive", x, y); mouse(WM_MOUSEMOVE, x, y); logf("0.25 s after the wheel: %s", dbg("state").c_str()); dbg("wheel\t120"); });
  at(.4, [] { logf("touchpad: %s", dbg("state").c_str()); click("Clipper"); });
  at(.1, [] { dbg("shot\t" + g_out + "/w3.png"); });
  at(.8, [] { logf("%s", dbg("state").c_str()); dbg("shot\t" + g_out + "/w4.png"); });
#ifdef _WIN32
  at(.1, [] { for (int k : { 'S', 'S', 'L' }) send(WM_KEYDOWN, k, MapVirtualKey(k, 0) << 16); });
#else
  at(.1, [] { for (int k : { 'S', 'S', 'L' }) send(WM_KEYDOWN, k, FVIRTKEY); });
#endif
  at(.8, [] { logf("typed ssl: %s", dbg("state").c_str()); dbg("shot\t" + g_out + "/w5.png"); send(WM_KEYDOWN, VK_RIGHT, FVIRTKEY); });
  at(.4, [] { logf("right arrow: %s", dbg("state").c_str()); send(WM_KEYDOWN, VK_RETURN, FVIRTKEY); logf("Enter -> '%s'", event().c_str()); send(WM_KEYDOWN, VK_ESCAPE, FVIRTKEY); send(WM_KEYDOWN, VK_ESCAPE, FVIRTKEY); });
  at(.7, [] { logf("Esc twice: %s", dbg("state").c_str()); });
  at(.1, [] { int x, y; where("Massive", x, y); mouse(WM_MOUSEMOVE, x, y); mouse(WM_LBUTTONDOWN, x, y); mouse(WM_LBUTTONUP, x, y); logf("click -> '%s'", event().c_str()); });
  at(.1, [] { RECT r; GetClientRect(overlay(), &r); const int x = r.right - 40, y = abs((int)(r.bottom - r.top)) - 27; mouse(WM_MOUSEMOVE, x, y); mouse(WM_LBUTTONDOWN, x, y); mouse(WM_LBUTTONUP, x, y); logf("folders button -> '%s'", event().c_str()); });
  at(.2, [] { mouse(WM_LBUTTONDOWN, 300, 74); mouse(WM_LBUTTONUP, 300, 74); logf("empty space -> '%s'", event().c_str()); viewClose(true); });
  at(.8, [] { logf("closed: %s, front is main: %d", isOpen() ? "no" : "yes", GetForegroundWindow() == g_main); });
  at(.2, [] { viewOpen(); });
  at(.8, [] { int x, y; where("Massive", x, y); mouse(WM_MOUSEMOVE, x, y); mouse(WM_LBUTTONDOWN, x, y); mouse(WM_MOUSEMOVE, x + 30, y + 5); logf("drag -> '%s'", event().c_str()); });
  at(.3, [] { ((void (*)(const char *))g_api["PluginPicker_ViewDragLabel"])("→ 1 · Vocal"); });
  at(.3, [] { dbg("shot\t" + g_out + "/w6.png"); mouse(WM_LBUTTONUP, 0, 0); logf("drop -> '%s'", event().c_str()); viewClose(false); });
  at(.4, [] { logf("closed: %s", isOpen() ? "no" : "yes");
    str r = ((const char *(*)(void *, const char *, const char *))g_api["PluginPicker_Capture"])((void *)g_fx, (g_out + "/cap.png").c_str(), (g_out + "/cap_s.png").c_str()); logf("capture: %s", r.c_str()); });
  at(.3, [] { SetForegroundWindow(g_fx); SetFocus(g_plug); });
  at(.3, [] {
    const int before = g_runs; logf("%s", dbg("keys").c_str()); logf("focus in the plugin: %d, front: %d", GetFocus() == g_plug, GetForegroundWindow() == g_fx);
#ifdef _WIN32
    keybd_event(VK_CONTROL, 0, 0, 0); keybd_event('P', 0, 0, 0); keybd_event('P', 0, KEYEVENTF_KEYUP, 0); keybd_event(VK_CONTROL, 0, KEYEVENTF_KEYUP, 0); for (int i = 0; i < 20; i++) pump();
#else
    send(WM_KEYDOWN, 'P', FVIRTKEY | FCONTROL);
#endif
    logf("Ctrl+P inside a plugin: %d", g_runs - before); });
  at(.3, [] { HWND b = GetDlgItem(g_fx, 58211); logf("Picker button: %s", b ? "found" : "missing"); if (b) { SendMessage(b, WM_LBUTTONDOWN, 0, MAKELPARAM(5, 5)); SendMessage(b, WM_LBUTTONUP, 0, MAKELPARAM(5, 5)); } });
  // the setting "Plugin Picker in FX windows": 1 a button, 2 Add opens the picker, 0 nothing
  auto add = [](const char *what) { const int before = g_runs; HWND a = GetDlgItem(g_fx, 1075); logf("%s:", what);
#ifdef _WIN32
    SendMessage(a, BM_CLICK, 0, 0);
#else
    SendMessage(a, WM_LBUTTONDOWN, 0, MAKELPARAM(5, 5)); SendMessage(a, WM_LBUTTONUP, 0, MAKELPARAM(5, 5));
#endif
    logf("  picker opened: %d, Picker button: %s", g_runs - before, GetDlgItem(g_fx, 58211) ? "there" : "none"); };
  at(.3, [add] { add("mode 1, Add"); g_ext["fxbutton"] = "2"; });
  at(.7, [add] { add("mode 2, Add"); SendMessage(g_fx, WM_COMMAND, 1075, 0); logf("  ^ the A key"); SendMessage(g_fx, WM_COMMAND, 1058, (LPARAM)GetDlgItem(g_fx, 1058)); });
#ifdef _WIN32
  at(.2, [add] { SetForegroundWindow(g_fx); keybd_event(VK_MENU, 0, 0, 0); for (int i = 0; i < 5; i++) pump(); add("mode 2, Alt+Add"); keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, 0); });
#else
  at(.2, [add] { system("xdotool keydown ctrl"); for (int i = 0; i < 20; i++) { pump(); usleep(5000); } add("mode 2, Ctrl+Add"); system("xdotool keyup ctrl"); });
#endif
  at(.3, [add] { add("mode 2, Add again"); g_ext["fxbutton"] = "0"; });
  at(.7, [add] { add("mode 0, Add"); g_ext["fxbutton"] = "1"; });
  at(.7, [add] { add("mode 1, Add"); g_ext["fxbutton"] = "2"; });
  at(.7, [add] { HWND x = g_fx; add("mode 2, Add"); (void)x; });
  at(.3, [] { HMENU m = CreatePopupMenu(); g_menu("Main extensions", m, 0); logf("menu items: %d", GetMenuItemCount(m)); DestroyMenu(m); });
  at(.3, [] { viewOpen(); });
  at(.5, [] { const int before = g_runs;
#ifdef _WIN32
    keybd_event(VK_CONTROL, 0, 0, 0); keybd_event('P', 0, 0, 0); keybd_event('P', 0, KEYEVENTF_KEYUP, 0); keybd_event(VK_CONTROL, 0, KEYEVENTF_KEYUP, 0); for (int i = 0; i < 20; i++) pump();
#else
    send(WM_KEYDOWN, 'P', FVIRTKEY | FCONTROL);
#endif
    logf("Ctrl+P in the open picker: %d, query: %s", g_runs - before, dbg("state").c_str()); });
  at(.4, [] { auto pic = (const char *(*)(const char *, const char *, const char *))g_api["PluginPicker_SetPicture"]; auto br = (const char *(*)(const char *, int, const char *, const char *))g_api["PluginPicker_CaptureBridged"];
    logf("chosen picture: %s", pic((g_out + "/cap.png").c_str(), (g_out + "/own.png").c_str(), (g_out + "/own_s.png").c_str())); logf("chosen picture, jpg: %s", pic((g_out + "/own.jpg").c_str(), (g_out + "/ownj.png").c_str(), (g_out + "/ownj_s.png").c_str()));
    logf("chosen picture, not one: %s", pic(g_view.c_str(), (g_out + "/no.png").c_str(), (g_out + "/no_s.png").c_str()));
    logf("bridged by name: %s", str(br("old one", 0, (g_out + "/br.png").c_str(), (g_out + "/br_s.png").c_str())).c_str()); logf("bridged, other name: %s", br("something", 0, (g_out + "/brx.png").c_str(), (g_out + "/brx_s.png").c_str())); logf("bridged, any: %s", br("something", 1, (g_out + "/bra.png").c_str(), (g_out + "/bra_s.png").c_str())); });
  at(.4, [] { auto reload = (bool (*)())g_api["PluginPicker_ReloadCategories"]; auto exists = (bool (*)(const char *))g_api["PluginPicker_Exists"];
    for (int i = 0; i < 2; i++) { const int ok = reload(); logf("categories, browser hidden: %d, left open: %d", ok, GetToggleCommandState(40271)); }
    Main_OnCommand(40271, 0); { const int ok = reload(); logf("categories, browser open: %d, left open: %d", ok, GetToggleCommandState(40271)); } Main_OnCommand(40271, 0);
    logf("exists: file %d, folder %d, missing %d, missing folder %d, empty %d", exists(g_view.c_str()), exists(g_out.c_str()), exists((g_out + "/nothing.dll").c_str()), exists((g_out + "/no/nothing.dll").c_str()), exists("")); });
  at(.1, [] { viewClose(false); });
  at(.4, [] { realClick("slots off, FX button", 20, 30, 60); g_ext["fxslots"] = "1"; realClick("slots on, FX button", 20, 30, 60); realClick("empty slot", 50, 30, 60); realClick("a slot with a plugin", 80, 30, 60); realClick("empty slot, held for long", 50, 30, 1200);
    realClick("empty slot, quick", 50, 30, 0); realClick("with Alt or Ctrl", 50, 30, 60, "k"); realClick("elsewhere", 300, 300, 60);
    logf("a moment later: %s", dbg("slots").c_str());
    Main_OnCommand(40271, 0); for (int i = 0; i < 20; i++) { for (auto t : g_timers) if (t) t(); pump(); } logf("the browser was opened by an action: %s", IsWindowVisible(g_browser) ? "stays" : "closed"); realClick("FX button while the browser is open", 20, 30, 60); });
  at(.4, [] { logf("END"); g_quit = true; });
}

// does the mouse get through while frames are drawn? PP_INPUT=1, Windows
static str hoverNow() { const str t = dbg("state"); const size_t i = t.find("hover="); return i == str::npos ? "" : t.substr(i + 6, t.find(' ', i) - i - 6); }
static double scrollNow() { const str t = dbg("state"); const size_t i = t.find(" x="); return i == str::npos ? 0 : atof(t.c_str() + i + 3); }
#ifdef _WIN32
static double now_() { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return (double)c.QuadPart / f.QuadPart; }
#endif
static void input()
{
#ifdef _WIN32
  at(.2, [] { viewOpen(); });
  at(1.5, [] {
    int x, y; where("Massive", x, y); mouse(WM_MOUSEMOVE, x, y); const str a = hoverNow(); int gap = 0, b = 0; str n;
    for (int k = x; k < x + 900 && !b; k += 2) { mouse(WM_MOUSEMOVE, k, y); const str h = hoverNow(); if (h == "-" && !gap) gap = k; if (h != "-" && h != a && gap) { b = k + 20; n = h; } }
    mouse(WM_MOUSEMOVE, 5, 5); double sum = 0, worst = 0; int late = 0;
    for (int round = 0; round < 8; round++) {
      auto run = [](int ms) { const DWORD t = GetTickCount(); while (GetTickCount() - t < (DWORD)ms) pump(); };
      SetCursorPos(x, y); run(700); std::atomic<DWORD> there(0);
      std::thread hand([&] { SetCursorPos(gap + 4, y); Sleep(30); SetCursorPos(b, y); there = GetTickCount(); });
      const DWORD t = GetTickCount(); DWORD seen = 0;                                      // the loop of REAPER: one message at a time
      while (GetTickCount() - t < 1500 && !seen) { MSG m; if (PeekMessage(&m, NULL, 0, 0, PM_REMOVE)) DispatchMessage(&m); if (there && hoverNow() == n) seen = GetTickCount(); }
      hand.join(); const double d = seen ? (double)(seen - there) : 1500; sum += d; worst = std::max(worst, d); run(300);
    }
    logf("hover on the next plugin after %.0f ms, worst %.0f ms", sum / 8, worst);
  });
  at(.5, [] {
    SetCursorPos(600, 300); { const DWORD t = GetTickCount(); while (GetTickCount() - t < 500) pump(); }
    std::atomic<bool> done(false); std::thread hand([&] { for (int i = 0; i < 10; i++) { mouse_event(MOUSEEVENTF_WHEEL, 0, 0, (DWORD)-120, 0); Sleep(70); } done = true; });
    const double t0 = now_(); double px = scrollNow(), pt = t0; std::vector<double> v;
    while (!done) { MSG m; if (PeekMessage(&m, NULL, 0, 0, PM_REMOVE)) DispatchMessage(&m); const double t = now_(); if (t - pt > .035) { const double x = scrollNow(); v.push_back((x - px) / (t - pt)); px = x; pt = t; } }
    hand.join(); str o; double lo = 1e9, hi = 0; for (size_t i = 0; i < v.size(); i++) { char c[32]; snprintf(c, sizeof(c), "%.0f ", v[i]); o += c; if (i > 3) { lo = std::min(lo, v[i]); hi = std::max(hi, v[i]); } }
    logf("wheel, pixels a second every 35 ms: %s\n  slowest %.0f, fastest %.0f", o.c_str(), lo, hi);
  });
#endif
  at(.3, [] { g_quit = true; });
}

// only the speed: opening, scrolling, changing the category
static void bench()
{
  at(.3, [] { double t = secs(); viewOpen(); logf("open: %.0f ms", (secs() - t) * 1000); });
  at(4, [] { dbg("bench"); });
  at(2.6, [] { logf("scrolling: %s", dbg("bench").c_str()); dbg("shot\t" + g_out + "/bench.png"); dbg("wheel\t-120"); });
  at(1, [] { dbg("shot\t" + g_out + "/bench2.png"); dbg("zoom"); });
  at(2.6, [] { logf("zooming: %s", dbg("bench").c_str()); logf("END"); g_quit = true; });
}

int main(int argc, char **argv)
{
  int MW = 1366, MH = 760; if (getenv("PP_SIZE")) sscanf(getenv("PP_SIZE"), "%dx%d", &MW, &MH);
#ifdef _WIN32
  if (argc == 2 && !strcmp(argv[1], "--bridged")) {               // started as reaper_host32.exe: the window of a bridged plugin
    WNDCLASSA c = {}; c.lpfnWndProc = plugProc; c.lpszClassName = "HostPlug"; RegisterClassA(&c);
    CreateWindowA("HostPlug", "VST: Old One (Maker) (x86bridged)", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 700, 350, 420, 300, NULL, NULL, NULL, NULL);
    MSG m; while (GetMessage(&m, NULL, 0, 0) > 0) { TranslateMessage(&m); DispatchMessage(&m); } return 0;
  }
#endif
  if (argc < 4) return 1;
  g_view = argv[2]; g_out = argv[3]; g_dir = g_out + "/res"; g_log = fopen((g_out + "/log.txt").c_str(), "w");
  reaper_plugin_info_t rec = {}; rec.caller_version = REAPER_PLUGIN_VERSION; rec.Register = Register; rec.GetFunc = GetFunc;
#ifdef _WIN32
  SetProcessDPIAware(); INITCOMMONCONTROLSEX ic = { sizeof(ic), ICC_LISTVIEW_CLASSES }; InitCommonControlsEx(&ic);
  WNDCLASSA c = {}; c.lpfnWndProc = mainProc; c.lpszClassName = "HostMain"; c.hCursor = LoadCursor(NULL, IDC_ARROW); RegisterClassA(&c); c.lpfnWndProc = plugProc; c.lpszClassName = "HostPlug"; RegisterClassA(&c);
  WNDCLASSA d = {}; d.lpfnWndProc = fxProc; d.lpszClassName = "HostFx"; d.hbrBackground = (HBRUSH)(COLOR_3DFACE + 1); d.hCursor = LoadCursor(NULL, IDC_ARROW); RegisterClassA(&d);
  g_main = CreateWindowA("HostMain", "REAPER", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, MW, MH, NULL, NULL, NULL, NULL);
  g_fx = CreateWindowA("HostFx", "FX: Track 1 \"Vocal\"", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 200, 150, 640, 400, g_main, NULL, NULL, NULL);
  CreateWindowA("BUTTON", "Add", WS_CHILD | WS_VISIBLE, 3, 330, 46, 23, g_fx, (HMENU)1075, NULL, NULL); CreateWindowA("BUTTON", "Remove", WS_CHILD | WS_VISIBLE, 53, 330, 53, 23, g_fx, (HMENU)1058, NULL, NULL);
  CreateWindowA("SysListView32", "", WS_CHILD | WS_VISIBLE | WS_BORDER, 3, 2, 228, 325, g_fx, (HMENU)1076, NULL, NULL);
  g_plug = CreateWindowA("HostPlug", "", WS_CHILD | WS_VISIBLE, 238, 27, 380, 320, g_fx, NULL, NULL, NULL);
  HMODULE m = LoadLibraryA(argv[1]); if (!m) { logf("cannot load the extension: %d", (int)GetLastError()); return 2; }
  int (*entry)(HINSTANCE, reaper_plugin_info_t *); *(FARPROC *)&entry = GetProcAddress(m, "ReaperPluginEntry"); HINSTANCE hi = m;
#else
  SWELL_initargs(&argc, &argv); SWELL_Internal_PostMessage_Init(); SWELL_ExtendedAPI("APPNAME", (void *)"host");
  #undef min
  #undef max
  g_main = CreateDialogParam(NULL, (const char *)(INT_PTR)0x400001, NULL, (DLGPROC)mainProc, 0); SetWindowText(g_main, "REAPER"); SetWindowPos(g_main, NULL, 0, 0, MW, MH, SWP_NOZORDER); ShowWindow(g_main, SW_SHOW);
  g_fx = CreateDialogParam(NULL, (const char *)(INT_PTR)0x400001, g_main, (DLGPROC)fxProc, 0); SetWindowText(g_fx, "FX: Track 1 \"Vocal\""); SetWindowPos(g_fx, NULL, 200, 150, 640, 400, SWP_NOZORDER);
  SWELL_MakeSetCurParms(1, 1, 0, 0, g_fx, false, false); SWELL_MakeButton(0, "Add", 1075, 3, 330, 46, 23, 0); SWELL_MakeButton(0, "Remove", 1058, 53, 330, 53, 23, 0); SWELL_MakeControl("", 1076, "SysListView32", LVS_REPORT, 3, 2, 228, 325, 0); SWELL_MakeSetCurParms(1, 1, 0, 0, NULL, false, false);
  g_plug = CreateDialogParam(NULL, NULL, g_fx, (DLGPROC)plugProc, 0); SetWindowPos(g_plug, NULL, 238, 27, 380, 320, SWP_NOZORDER); ShowWindow(g_plug, SW_SHOW); ShowWindow(g_fx, SW_SHOW);
  void *m = dlopen(argv[1], RTLD_NOW); if (!m) { logf("cannot load the extension: %s", dlerror()); return 2; }
  extern void *hostSwell(const char *); int (*init)(HINSTANCE, unsigned, void *); *(void **)&init = dlsym(m, "SWELL_dllMain"); init(0, 1, (void *)hostSwell);
  int (*entry)(HINSTANCE, reaper_plugin_info_t *); *(void **)&entry = dlsym(m, "ReaperPluginEntry"); HINSTANCE hi = 0;
#endif
  rec.hwnd_main = g_main; const int ok = entry(hi, &rec); logf("entry: %d, api functions: %d", ok, (int)g_api.size());
  if (getenv("PP_SCALE")) dbg(str("scale\t") + getenv("PP_SCALE"));
  if (getenv("PP_BENCH")) bench(); else if (getenv("PP_INPUT")) input(); else scenario(); size_t i = 0; double t = secs(), tick = t; g_ext["resident"] = "0";
  while (!g_quit) {
    pump();
    if (secs() - tick > .03) { tick = secs(); for (size_t k = 0; k < g_timers.size(); k++) if (g_timers[k]) g_timers[k](); }
    if (i < g_steps.size() && secs() - t > g_steps[i].wait) { g_steps[i++].f(); t = secs(); }
  }
  g_ext["fxbutton"] = "2"; entry(hi, NULL); { const int before = g_runs; SendMessage(g_fx, WM_COMMAND, 1075, (LPARAM)GetDlgItem(g_fx, 1075)); logf("after unloading, Add runs the picker: %d", g_runs - before); } DestroyWindow(g_fx); logf("unloaded"); fclose(g_log);
  return 0;
}
