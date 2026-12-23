// Finds the on-screen REAPER window whose title contains the plugin name.
// Prints: "<status> <window id> <width> <height>"; status is ok, noperm or nowindow.
ObjC.import('CoreGraphics');
ObjC.import('Foundation');
ObjC.bindFunction('CGPreflightScreenCaptureAccess', ['bool', []]);
ObjC.bindFunction('CGRequestScreenCaptureAccess', ['bool', []]);
function run(argv) {
  var want = argv[0].toLowerCase();
  if (!$.CGPreflightScreenCaptureAccess()) { $.CGRequestScreenCaptureAccess(); return 'noperm 0 0 0'; }
  var list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1 | 16, 0)));
  for (var i = 0; i < list.length; i++) {
    var w = list[i];
    if (!/reaper/i.test(w.kCGWindowOwnerName || '')) continue;
    var t = (w.kCGWindowName || '').toLowerCase();
    if (t.indexOf(want) < 0 || t.indexOf('plugin picker') === 0) continue;
    var b = w.kCGWindowBounds;
    if (b.Width < 80 || b.Height < 60) continue;
    return ['ok', w.kCGWindowNumber, Math.round(b.Width), Math.round(b.Height)].join(' ');
  }
  return 'nowindow 0 0 0';
}
