// Plugin Picker: tiny REAPER extension.
// Registers four actions and an "Extensions > Plugin Picker" menu, each of which runs a Lua script
// from the folder they were installed to. The overlay is in picker_view*, everything else in the Lua scripts.
#ifdef _WIN32
  #include <windows.h>
#else
  #include <dlfcn.h>
  #include <sys/stat.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
  #include "../WDL/swell/swell-types.h"
#elif !defined(_WIN32)
  #include "../WDL/swell/swell.h"
#endif
#include "reaper_plugin.h"
#include "picker_view.h"

#ifdef _WIN32
  #define EXPORT extern "C" __declspec(dllexport)
#else
  #define EXPORT extern "C" __attribute__((visibility("default")))
#endif

static const char *(*GetResourcePath)();
static int  (*GetToggleCommandState)(int cmd);
static int  (*AddRemoveReaScript)(bool add, int section, const char *fn, bool commit);
static void (*Main_OnCommand)(int cmd, int flag);
static bool (*AddExtensionsMainMenu)();
static void (*ShowConsoleMsg)(const char *);
static const char *(*GetExtState)(const char *section, const char *key);
static MediaTrack *(*GetThingFromPoint)(int x, int y, char *info, int size);
static double (*GetMediaTrackInfo_Value)(MediaTrack *, const char *);
static void (*SetExtState)(const char *section, const char *key, const char *value, bool persist);

static const char *(*EnumerateSubdirectories)(const char *path, int idx);
static bool (*file_exists)(const char *);

#ifdef __APPLE__
static HMENU (*pCreatePopupMenu)();
static void  (*pInsertMenu)(HMENU, int, unsigned int, UINT_PTR, const char *);
static int   (*pGetMenuItemCount)(HMENU);
static LRESULT (*pSendMessage)(HWND, UINT, WPARAM, LPARAM);
#else
static HMENU pCreatePopupMenu() { return CreatePopupMenu(); }
static void  pInsertMenu(HMENU m, int at, unsigned int f, UINT_PTR id, const char *s) { InsertMenu(m, at, f, id, s); }
static int   pGetMenuItemCount(HMENU m) { return GetMenuItemCount(m); }
static LRESULT pSendMessage(HWND h, UINT m, WPARAM w, LPARAM l) { return SendMessage(h, m, w, l); }
#endif

struct Item { const char *id, *name, *menu, *script; int cmd; };
static Item g_items[] = {
  { "PLUGINPICKER_OPEN",     "Plugin Picker: Open",                "Open",               "PluginPicker.lua",          0 },
  { "PLUGINPICKER_SETTINGS", "Plugin Picker: Settings",            "Settings...",        "PluginPicker_Settings.lua", 0 },
  { "PLUGINPICKER_SCAN",     "Plugin Picker: Scan new plugins",  "Scan new plugins", "PluginPicker_Scan.lua",     0 },
  { "PLUGINPICKER_CATEGORIES", "Plugin Picker: Manage categories", "Manage categories...", "PluginPicker_Categories.lua", 0 },
};
static const int N = (int)(sizeof(g_items) / sizeof(g_items[0]));
static custom_action_register_t g_reg[N];

// ReaPack installs to Scripts/<repository>/Extensions/PluginPicker, install.sh to Scripts/PluginPicker.
static const char *script_dir()
{
  static char dir[4096];
  char test[4200];
  if (dir[0]) { snprintf(test, sizeof(test), "%s/PluginPicker.lua", dir); if (file_exists(test)) return dir; }
  char root[2048];
  snprintf(root, sizeof(root), "%s/Scripts", GetResourcePath());
  if (EnumerateSubdirectories) {
    EnumerateSubdirectories(root, -1);           // forget what was read earlier
    for (int i = 0; ; i++) {
      const char *d = EnumerateSubdirectories(root, i);
      if (!d || !*d) break;
      snprintf(dir, sizeof(dir), "%s/%s/Extensions/PluginPicker", root, d);
      snprintf(test, sizeof(test), "%s/PluginPicker.lua", dir);
      if (file_exists(test)) return dir;
    }
  }
  snprintf(dir, sizeof(dir), "%s/PluginPicker", root);
  return dir;
}

static void run_script(const char *name)
{
  char path[4400];
  snprintf(path, sizeof(path), "%s/%s", script_dir(), name);
  const int cmd = AddRemoveReaScript(true, 0, path, true);
  if (cmd) Main_OnCommand(cmd, 0);
  else if (ShowConsoleMsg) {
    char msg[4600];
    snprintf(msg, sizeof(msg), "Plugin Picker: script not found: %s\n", path);
    ShowConsoleMsg(msg);
  }
}

static const char *g_chain;                        // FX window whose button was clicked
static bool dispatch(int cmd)
{
  static bool busy;
  if (busy || !cmd) return false;
  for (int i = 0; i < N; i++) if (g_items[i].cmd == cmd) {
    busy = true;
    if (i == 0 && SetExtState) SetExtState("PluginPicker", "chain", g_chain ? g_chain : PPChainFocused(), false);
    run_script(g_items[i].script);
    busy = false;
    return true;
  }
  return false;
}
static bool hookCommand(int cmd, int) { return dispatch(cmd); }
static bool hookCommand2(KbdSectionInfo *sec, int cmd, int, int, int, HWND)
{
  if (sec && sec->uniqueID != 0 && sec->uniqueID != 100) return false;
  return dispatch(cmd);
}

static void menuHook(const char *id, void *menu, int flag)
{
  if (flag != 0 || !id || strcmp(id, "Main extensions") || !menu) return;
  HMENU sub = pCreatePopupMenu();
  if (!sub) return;
  for (int i = 0; i < N; i++)
    pInsertMenu(sub, i, MF_BYPOSITION | MF_STRING, (UINT_PTR)g_items[i].cmd, g_items[i].menu);
  pInsertMenu((HMENU)menu, pGetMenuItemCount((HMENU)menu), MF_BYPOSITION | MF_POPUP, (UINT_PTR)sub, "Plugin Picker");
}

// ---- shortly after REAPER has started: read the pictures of the last session, on other threads.
// REAPER's plugin list is not touched here. Its first use takes REAPER seconds, on Windows sometimes much longer,
// and that time belongs to the first opening of the picker, not to the start of REAPER.
static int (*g_register)(const char *, void *);
static void startup_timer()
{
  static int ticks;
  if (++ticks < 90) return;                      // about three seconds
  g_register("-timer", (void *)startup_timer);
  const char *on = GetExtState("PluginPicker", "resident");
  char path[2100];
  snprintf(path, sizeof(path), "%s/Data/PluginPicker/view.tsv", GetResourcePath());
  if (!(on && !strcmp(on, "0")) && file_exists(path)) PPViewPreload(path);
  const char *deck = GetExtState("PluginPicker", "deck");
  if (deck && !strcmp(deck, "1")) {              // the script tells the Stream Deck plugin where this REAPER keeps its files
    SetExtState("PluginPicker", "preload", "2", false);
    run_script(g_items[0].script);
  }
}

// ---- small services for the scripts
// Is there a file or folder? Asks for its attributes only. Opening a plugin file makes virus scanners read all of it.
static bool path_exists(const char *path)
{
  if (!path || !*path) return false;
#ifdef _WIN32
  wchar_t w[4096];
  if (!MultiByteToWideChar(CP_UTF8, 0, path, -1, w, 4096)) return true;
  if (GetFileAttributesW(w) != INVALID_FILE_ATTRIBUTES) return true;
  const DWORD e = GetLastError();
  return e != ERROR_FILE_NOT_FOUND && e != ERROR_PATH_NOT_FOUND;       // no access, drive asleep: not the same as gone
#else
  struct stat st;
  return stat(path, &st) == 0;
#endif
}
// REAPER reads its categories once. "Scan for new plugins" in its FX browser (F5) makes it read them again.
// A browser that is not open is created and hidden again before anything is drawn.
static bool reload_categories()
{
  enum { SHOW_BROWSER = 40271, RESCAN = 40235 };
#ifdef __APPLE__
  if (!pSendMessage) return false;
#endif
  HWND b = (HWND)PPFindBrowser();
  const bool opened = !b;
  if (opened) {
    if (!GetToggleCommandState || GetToggleCommandState(SHOW_BROWSER) == 1) return false;
    Main_OnCommand(SHOW_BROWSER, 0);
    b = (HWND)PPFindBrowser();
  }
  if (b) pSendMessage(b, WM_COMMAND, RESCAN, 0);
  if (opened && GetToggleCommandState(SHOW_BROWSER) == 1) Main_OnCommand(SHOW_BROWSER, 0);
  return b != 0;
}

// ---- a key of the Stream Deck plugin was pressed: it leaves a small file, the script adds the plugin and answers
static bool deck_take(char *text, int size)      // reads and removes the file
{
  static char path[2100];
  if (!path[0]) snprintf(path, sizeof(path), "%s/Data/PluginPicker/deck-command.txt", GetResourcePath());
#ifdef _WIN32
  static wchar_t wide[2100];
  if (!wide[0]) MultiByteToWideChar(CP_UTF8, 0, path, -1, wide, 2100);
  FILE *f = _wfopen(wide, L"rb");
#else
  FILE *f = fopen(path, "rb");
#endif
  if (!f) return false;
  const size_t n = fread(text, 1, size - 1, f);
  text[n] = 0;
  fclose(f);
#ifdef _WIN32
  return _wremove(wide) == 0 && n > 0;
#else
  return remove(path) == 0 && n > 0;
#endif
}
static void deck_timer()                         // about 30 times a second
{
  static char version[2100];                     // written by the Stream Deck plugin; without it there is nothing to wait for
  static int tick = -1;
  static bool wanted;
  char text[1024];
  tick++;
  if (tick == 0) {
    snprintf(version, sizeof(version), "%s/Data/PluginPicker/deck-version.txt", GetResourcePath());
    deck_take(text, sizeof(text));               // a file from before the start is only removed
  }
  if (tick % 64 == 0) wanted = file_exists(version);
  if (!wanted || tick % 2) return;
  if (deck_take(text, sizeof(text))) { SetExtState("PluginPicker", "deck_add", text, false); run_script("PluginPicker_Deck.lua"); }
}

#ifdef __APPLE__
// ---- access to the SWELL functions that REAPER itself provides
typedef void *(*GetFuncT)(const char *);
static GetFuncT g_swell;
#endif

// ---- the overlay (picker_view.mm), made available to the Lua scripts
static HWND g_main;
#define ARG(i) ((const char *)a[i])
static void *va_open(void **a, int n)    { return (void *)(INT_PTR)(n >= 1 && PPViewOpen(ARG(0)) ? 1 : 0); }
static void *va_refresh(void **a, int n) { return (void *)(INT_PTR)(n >= 1 && PPViewRefresh(ARG(0)) ? 1 : 0); }
static void *va_close(void **a, int n)   { PPViewClose(n >= 1 && a[0] != 0); return 0; }
static void *va_event(void **, int)      { return (void *)PPViewEvent(); }
static void *va_say(void **a, int n)     { if (n >= 1) PPViewSay(ARG(0)); return 0; }
static void *va_target(void **a, int n)  { if (n >= 1) PPViewTarget(ARG(0)); return 0; }
static void *va_label(void **a, int n)   { if (n >= 1) PPViewDragLabel(ARG(0)); return 0; }
static void *va_preload(void **a, int n) { if (n >= 1) PPViewPreload(ARG(0)); return 0; }
static void *va_capture(void **a, int n) { return (void *)(n >= 3 ? PPCapture(a[0], ARG(1), ARG(2)) : "fail"); }
static void *va_debug(void **a, int n)   { return (void *)(n >= 1 ? PPViewDebug(ARG(0)) : ""); }
static void *va_bridged(void **a, int n) { return (void *)(n >= 4 ? PPCaptureBridged(ARG(0), (int)(INT_PTR)a[1], ARG(2), ARG(3)) : "nowindow"); }
static void *va_picture(void **a, int n) { return (void *)(n >= 3 ? PPSetPicture(ARG(0), ARG(1), ARG(2)) : "fail"); }
static void *va_exists(void **a, int n)  { return (void *)(INT_PTR)(n >= 1 && path_exists(ARG(0)) ? 1 : 0); }
static void *va_fonts(void **a, int n)   { return (void *)PPFonts(n >= 1 ? ARG(0) : ""); }
static void *va_reload(void **, int)     { return (void *)(INT_PTR)(reload_categories() ? 1 : 0); }
struct Api { const char *name; void *func; void *vararg; const char *def; };
#define API(n, f, v, d) { "API_PluginPicker_" n "\0APIvararg_PluginPicker_" n "\0APIdef_PluginPicker_" n "\0", (void *)f, (void *)v, d }
// Types: ReaScript takes only its basic ones here. A window is void*, HWND is refused when a script calls the function.
static const Api g_api[] = {
  API("ViewOpen",      PPViewOpen,      va_open,    "bool\0const char*\0file\0Plugin Picker internal: shows the overlay."),
  API("ViewRefresh",   PPViewRefresh,   va_refresh, "bool\0const char*\0file\0Plugin Picker internal: new data for the open overlay."),
  API("ViewClose",     PPViewClose,     va_close,   "void\0bool\0animated\0Plugin Picker internal: hides the overlay."),
  API("ViewEvent",     PPViewEvent,     va_event,   "const char*\0\0\0Plugin Picker internal: next user action."),
  API("ViewSay",       PPViewSay,       va_say,     "void\0const char*\0text\0Plugin Picker internal: short message."),
  API("ViewTarget",    PPViewTarget,    va_target,  "void\0const char*\0text\0Plugin Picker internal: name of the destination."),
  API("ViewDragLabel", PPViewDragLabel, va_label,   "void\0const char*\0text\0Plugin Picker internal: label under a dragged plugin."),
  API("ViewPreload",   PPViewPreload,   va_preload, "void\0const char*\0file\0Plugin Picker internal: reads thumbnails ahead."),
  API("Capture",       PPCapture,       va_capture, "const char*\0void*,const char*,const char*\0hwnd,big,small\0Plugin Picker internal: saves a picture of a plugin window (Windows, Linux)."),
  API("CaptureBridged", PPCaptureBridged, va_bridged, "const char*\0const char*,int,const char*,const char*\0name,any,big,small\0Plugin Picker internal: saves a picture of the window of a bridged plugin (Windows)."),
  API("SetPicture",    PPSetPicture,    va_picture, "const char*\0const char*,const char*,const char*\0file,big,small\0Plugin Picker internal: takes a picture file as the preview of a plugin."),
  API("Exists",        path_exists,     va_exists,  "bool\0const char*\0path\0Plugin Picker internal: is there a file or folder? Does not open it."),
  API("ReloadCategories", reload_categories, va_reload, "bool\0\0\0Plugin Picker internal: REAPER reads the categories of its FX browser again."),
  API("Fonts",         PPFonts,         va_fonts,   "const char*\0const char*\0family\0Plugin Picker internal: the fonts of the system, or the faces of one of them."),
  API("ViewDebug",     PPViewDebug,     va_debug,   "const char*\0const char*\0command\0Plugin Picker internal: used by the tests."),
};

// ---- FX chain windows: button and shortcut
static int  (*CountActionShortcuts)(KbdSectionInfo *, int cmd);
static bool (*GetActionShortcutDesc)(KbdSectionInfo *, int cmd, int idx, char *desc, int size);
static KbdSectionInfo *(*SectionFromUniqueID)(int);
static void (*kbd_formatKeyName)(ACCEL *, char *);
#ifdef __APPLE__
static int  (*pMacKey)(void *nsevent, int *flags);
static BOOL (*pGetText)(HWND, int, char *, int);
#endif
static void chain_open(const char *title) { g_chain = title; dispatch(g_items[0].cmd); g_chain = 0; }
#ifdef __APPLE__
static void chain_title(void *view, char *text, int size) { if (pGetText) pGetText((HWND)view, 0, text, size); }
#else
static void chain_title(void *view, char *text, int size) { GetWindowText((HWND)view, text, size); }
#endif
static int chain_mode()                          // setting "Picker in FX windows"
{
  const char *s = GetExtState ? GetExtState("PluginPicker", "fxbutton") : "";
  const int m = s && *s >= '0' && *s <= '2' && !s[1] ? *s - '0' : PP_AFTER;
  if (m != PP_REPLACE) return m;
  char path[4400];                               // scripts removed, extension still loaded: Add stays REAPER's own
  snprintf(path, sizeof(path), "%s/%s", script_dir(), g_items[0].script);
  return file_exists(path) ? m : PP_OFF;
}
static void press_cancel(void *view) { if (pSendMessage) pSendMessage((HWND)view, WM_COMMAND, IDCANCEL, 0); }
static bool slots_on()                           // setting "Picker for FX buttons and empty slots"
{
  const char *s = GetThingFromPoint && GetMediaTrackInfo_Value && GetExtState ? GetExtState("PluginPicker", "fxslots") : "";
  if (!s || strcmp(s, "1")) return false;
  char path[4400];
  snprintf(path, sizeof(path), "%s/%s", script_dir(), g_items[0].script);
  return file_exists(path);
}
// "tcp.fx", "mcp.fxin" (input FX) and "mcp.fxlist 3" are ours, "mcp.fxlist 3 fx:3" has a plugin in it
static const char *slot_at(int x, int y)         // "spot:" number of the track, -1 for the master : 1 for input FX : slot or -1
{
  static char out[64]; char info[256] = ""; out[0] = 0;
  MediaTrack *t = GetThingFromPoint(x, y, info, sizeof(info));
  const char *p = strstr(info, "cp.fx"); int slot = -1;
  if (!t || !p) return out;
  p += 5;
  const bool rec = !strcmp(p, "in");
  if (!strncmp(p, "list ", 5)) { if (p[5] < '0' || p[5] > '9' || strchr(p + 5, ' ')) return out; slot = atoi(p + 5); }
  else if (*p && !rec) return out;
  snprintf(out, sizeof(out), "spot:%d:%d:%d", (int)GetMediaTrackInfo_Value(t, "IP_TRACKNUMBER"), rec, slot);
  return out;
}
static bool chain_shortcut(void *event)
{
  if (!CountActionShortcuts || !GetActionShortcutDesc || !SectionFromUniqueID || !kbd_formatKeyName) return false;
  KbdSectionInfo *sec = SectionFromUniqueID(0);
  const int n = sec ? CountActionShortcuts(sec, g_items[0].cmd) : 0;
  if (n <= 0) return false;
  char want[256], got[2][256] = { "", "" };
  ACCEL a = { 0 };
#ifdef __APPLE__
  if (!pMacKey) return false;
  int flags = 0;
  a.key = (unsigned short)pMacKey(event, &flags); a.fVirt = (unsigned char)flags;
  kbd_formatKeyName(&a, got[0]);
  const int latin = PPLatinKey(event);           // the same key on a Latin layout
  if (latin) { a.key = (unsigned short)latin; a.fVirt = (unsigned char)(flags | FVIRTKEY); kbd_formatKeyName(&a, got[1]); }
#else
  const long long *m = (const long long *)event;
  a.key = (unsigned short)m[1];
  a.fVirt = (unsigned char)(FVIRTKEY | PPKeyMods((LPARAM)m[2]));
  kbd_formatKeyName(&a, got[0]);
#endif
  for (int i = 0; i < n; i++) if (GetActionShortcutDesc(sec, g_items[0].cmd, i, want, sizeof(want)) && want[0])
    if (!strcmp(want, got[0]) || !strcmp(want, got[1])) return true;
  return false;
}

#ifndef __APPLE__
// While the overlay is open every key belongs to it, except the shortcut that closes it.
static int translate_key(MSG *msg, accelerator_register_t *)
{
  if ((msg->message == WM_KEYDOWN || msg->message == WM_SYSKEYDOWN)) {
    long long m[3] = { (long long)msg->message, (long long)msg->wParam, (long long)msg->lParam };
    const bool mod = (PPKeyMods(msg->lParam) & (FCONTROL | FALT)) || (msg->wParam >= VK_F1 && msg->wParam <= VK_F24);
    if (mod && PPViewKey((void *)msg->hwnd, 0, 0, 0) && chain_shortcut(m)) { chain_open(""); return 1; }
    if (PPChainKey((void *)msg->hwnd, msg->message, msg->wParam, msg->lParam)) return 1;
  }
  return PPViewKey((void *)msg->hwnd, msg->message, msg->wParam, msg->lParam) ? 1 : 0;
}
static accelerator_register_t g_accel = { translate_key, TRUE, NULL };
static void on_exit_() { PPViewQuit(); }
#endif

#ifdef __APPLE__
static void find_swell()
{
  // equivalent of: [[NSApp delegate] swellGetAPPAPIFunc]
  typedef void *(*MsgSend)(void *, void *);
  typedef signed char (*MsgSendSel)(void *, void *, void *);
  void *send = dlsym(RTLD_DEFAULT, "objc_msgSend");
  void *(*getClass)(const char *); *(void **)&getClass = dlsym(RTLD_DEFAULT, "objc_getClass");
  void *(*sel)(const char *);      *(void **)&sel      = dlsym(RTLD_DEFAULT, "sel_registerName");
  if (!send || !getClass || !sel) return;
  void *cls = getClass("NSApplication");
  void *app = cls ? ((MsgSend)send)(cls, sel("sharedApplication")) : 0;
  void *del = app ? ((MsgSend)send)(app, sel("delegate")) : 0;
  void *want = sel("swellGetAPPAPIFunc");
  if (del && ((MsgSendSel)send)(del, sel("respondsToSelector:"), want))
    g_swell = (GetFuncT)((MsgSend)send)(del, want);
}

EXPORT int SWELL_dllMain(HINSTANCE, unsigned int reason, void *getfunc)
{
  if (reason == 1 /* DLL_PROCESS_ATTACH */ && getfunc) g_swell = (GetFuncT)getfunc;
  return 1;
}
#endif

EXPORT int ReaperPluginEntry(HINSTANCE, reaper_plugin_info_t *rec)
{
  if (!rec) {
#ifndef __APPLE__
    PPViewQuit();
#endif
    return 0;
  }
  if (rec->caller_version != REAPER_PLUGIN_VERSION || !rec->GetFunc) return 0;
  *(void **)&GetResourcePath       = rec->GetFunc("GetResourcePath");
  *(void **)&AddRemoveReaScript    = rec->GetFunc("AddRemoveReaScript");
  *(void **)&Main_OnCommand        = rec->GetFunc("Main_OnCommand");
  *(void **)&GetToggleCommandState = rec->GetFunc("GetToggleCommandState");
  *(void **)&AddExtensionsMainMenu = rec->GetFunc("AddExtensionsMainMenu");
  *(void **)&ShowConsoleMsg        = rec->GetFunc("ShowConsoleMsg");
  *(void **)&GetExtState           = rec->GetFunc("GetExtState");
  *(void **)&GetThingFromPoint     = rec->GetFunc("GetThingFromPoint");
  *(void **)&GetMediaTrackInfo_Value = rec->GetFunc("GetMediaTrackInfo_Value");
  *(void **)&SetExtState           = rec->GetFunc("SetExtState");
  *(void **)&CountActionShortcuts  = rec->GetFunc("CountActionShortcuts");
  *(void **)&GetActionShortcutDesc = rec->GetFunc("GetActionShortcutDesc");
  *(void **)&SectionFromUniqueID   = rec->GetFunc("SectionFromUniqueID");
  *(void **)&kbd_formatKeyName     = rec->GetFunc("kbd_formatKeyName");
  *(void **)&EnumerateSubdirectories = rec->GetFunc("EnumerateSubdirectories");
  *(void **)&file_exists           = rec->GetFunc("file_exists");
  if (!GetResourcePath || !AddRemoveReaScript || !Main_OnCommand || !file_exists) return 0;

  for (int i = 0; i < N; i++) {
    g_reg[i].uniqueSectionId = 0;
    g_reg[i].idStr = g_items[i].id;
    g_reg[i].name  = g_items[i].name;
    g_items[i].cmd = rec->Register("custom_action", &g_reg[i]);
  }
  rec->Register("hookcommand",  (void *)hookCommand);
  rec->Register("hookcommand2", (void *)hookCommand2);

  g_main = rec->hwnd_main;
  PPViewInit((void *)g_main);
  for (const Api &f : g_api) {
    const char *reg = f.name, *va = reg + strlen(reg) + 1, *def = va + strlen(va) + 1;
    rec->Register(reg, f.func); rec->Register(va, f.vararg); rec->Register(def, (void *)f.def);
  }
  g_register = rec->Register;
  if (GetExtState && SetExtState) { rec->Register("timer", (void *)startup_timer); rec->Register("timer", (void *)deck_timer); }

#ifdef __APPLE__
  if (!g_swell) find_swell();
  if (g_swell && g_swell(0) == (void *)0x100) {
    *(void **)&pMacKey           = g_swell("SWELL_MacKeyToWindowsKey");
    *(void **)&pGetText          = g_swell("GetDlgItemText");
    *(void **)&pSendMessage      = g_swell("SendMessage");
    *(void **)&pCreatePopupMenu  = g_swell("CreatePopupMenu");
    *(void **)&pInsertMenu       = g_swell("SWELL_InsertMenu");
    *(void **)&pGetMenuItemCount = g_swell("GetMenuItemCount");
  }
  const bool menus = pCreatePopupMenu && pInsertMenu && pGetMenuItemCount;
#else
  const bool menus = true;
  rec->Register("timer", (void *)PPChainTick);
  rec->Register("<accelerator", (void *)&g_accel);
  rec->Register("atexit", (void *)on_exit_);
#endif
  if (menus && AddExtensionsMainMenu) {
    rec->Register("hookcustommenu", (void *)menuHook);
    AddExtensionsMainMenu();
  }
  static const PPHost host = { chain_open, chain_shortcut, chain_title, chain_mode, slots_on, press_cancel, slot_at };
  PPChainInit(&host);
  return 1;
}
