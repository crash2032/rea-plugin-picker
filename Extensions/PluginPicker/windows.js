// Finds the on-screen REAPER window whose title contains the plugin name. With a second argument it looks among the windows
// of reaper_host, the process of bridged plugins, and takes the only one there is whatever its title.
// Prints: "<status> <window id> <width> <height>"; status is ok, noperm or nowindow.
ObjC.import('CoreGraphics');
ObjC.import('Foundation');
ObjC.bindFunction('CGPreflightScreenCaptureAccess', ['bool', []]);
ObjC.bindFunction('CGRequestScreenCaptureAccess', ['bool', []]);
function run(argv) {
  var want = argv[0].toLowerCase();
  if (!$.CGPreflightScreenCaptureAccess()) { $.CGRequestScreenCaptureAccess(); return 'noperm 0 0 0'; }
  var list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1 | 16, 0)));
  var bridged = !!argv[1], only = null, count = 0;
  for (var i = 0; i < list.length; i++) {
    var w = list[i];
    var owner = w.kCGWindowOwnerName || '';
    if (bridged ? !/^reaper_host/i.test(owner) : !/reaper/i.test(owner)) continue;
    var t = (w.kCGWindowName || '').toLowerCase();
    var b = w.kCGWindowBounds;
    if (b.Width < 80 || b.Height < 60) continue;
    var found = ['ok', w.kCGWindowNumber, Math.round(b.Width), Math.round(b.Height)].join(' ');
    if (bridged) { only = found; count++; }
    if (t.indexOf(want) >= 0 && t.indexOf('plugin picker') !== 0) return found;
  }
  if (count === 1) return only;
  return 'nowindow 0 0 0';
}
