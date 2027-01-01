// Native picker overlay (picker_view.mm). Plain C++ so that the REAPER side needs no Cocoa headers.
// picker_view.mm implements it on macOS, picker_view_lice.cpp on Windows and Linux.
#pragma once
bool PPViewOpen(const char *itemsFile);          // shows the overlay over REAPER's main window
void PPViewClose(bool animated);
bool PPViewRefresh(const char *itemsFile);       // new data, same place
const char *PPViewEvent();                       // next event for the script, "" when there is none
void PPViewSay(const char *text);                // short message under the search field
void PPViewTarget(const char *text);             // where a click adds the plugin
void PPViewDragLabel(const char *text);          // label under a dragged thumbnail
void PPViewPreload(const char *itemsFile);       // read thumbnails into memory ahead of time
const char *PPViewDebug(const char *command);    // used by the tests
void PPViewInit(void *mainWindow);

// Windows: picture of a bridged plugin, whose window belongs to another process. name: part of the title; any: 1 takes the only such window
// whatever its title. Without a file name it only looks for the window: "found" or "nowindow"
const char *PPCaptureBridged(const char *name, int any, const char *big, const char *small);
// Any picture file as the preview of a plugin; "ok width height" or "fail"
const char *PPSetPicture(const char *file, const char *big, const char *small);
const char *PPCapture(void *hwnd, const char *big, const char *small);     // Windows, Linux: picture of a plugin window; "ok width height" or an error word
void *PPFindBrowser();                           // REAPER's FX browser window, open or hidden; 0 when it has not been used yet
// Fonts of the system. Without a name: the families, one per line. With one: "height of a line for size 1, tab, name of the regular face, tab, name of
// the bold one", or "" when there is no such family
const char *PPFonts(const char *family);
double PPViewScale();
void PPViewQuit();
#ifndef __APPLE__
bool PPViewKey(void *hwnd, unsigned int msg, WPARAM w, LPARAM l);          // true: it was for the overlay
bool PPChainKey(void *hwnd, unsigned int msg, WPARAM w, LPARAM l);         // true: the shortcut was pressed inside a plugin
void PPChainTick();
int PPKeyMods(LPARAM l);                         // FCONTROL, FALT, FSHIFT that belong to a key message
#endif

// The "Picker" button in FX chain windows, and the shortcut while a plugin has the keyboard.
enum { PP_OFF, PP_AFTER, PP_REPLACE };                         // no button, a button after Remove, or the Add button opens the picker
struct PPHost {
  void (*open)(const char *chain);                             // chain: title of the FX window the button is in
  bool (*isShortcut)(void *event);                             // NSEvent, or long long[3] = message, wParam, lParam; is this key press assigned to "Plugin Picker: Open"?
  void (*title)(void *view, char *text, int size);             // window text of a REAPER view
  int (*mode)();                                               // PP_OFF, PP_AFTER or PP_REPLACE
  // FX buttons and empty slots in the track panels and the mixer. REAPER handles the click; when that opens its FX browser, the picker takes over.
  bool (*slots)();                                             // is it switched on?
  void (*cancel)(void *view);                                  // presses Cancel in a window of REAPER
  const char *(*spot)(int x, int y);                           // what is there on the screen: the argument for open(), or "" when it is neither
};
void PPChainInit(const PPHost *host);
const char *PPChainFocused();                                  // title of the FX window in front, "" when it is another window

int PPLatinKey(void *nsevent);                                 // letter or digit printed on the pressed key of a US keyboard, 0 for others
