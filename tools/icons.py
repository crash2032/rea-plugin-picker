#!/usr/bin/env python3
"""Draws the icons of the settings window into Extensions/PluginPicker/icons.png: white on transparent, 48 px each. Needs cairocffi."""
import cairocffi as cairo, math, os
N, NAMES = 48, ['plugins', 'picker', 'categories', 'previews', 'deck', 'instruments']
s = cairo.ImageSurface(cairo.FORMAT_ARGB32, N * len(NAMES), N); c = cairo.Context(s)
c.set_source_rgb(1, 1, 1); c.set_line_width(6); c.set_line_cap(cairo.LINE_CAP_ROUND); c.set_line_join(cairo.LINE_JOIN_ROUND)
def rr(x, y, w, h, r):
    c.new_sub_path()
    for cx, cy, a in ((x+w-r, y+r, -90), (x+w-r, y+h-r, 0), (x+r, y+h-r, 90), (x+r, y+r, 180)): c.arc(cx, cy, r, math.radians(a), math.radians(a + 90))
    c.close_path()
def at(i): c.identity_matrix(); c.translate(i * N, 0); c.scale(.5, .5)
at(0)                                              # sliders of a plugin
for x, k in ((26, 58), (48, 34), (70, 52)):
    c.move_to(x, 20); c.line_to(x, k - 9); c.stroke(); c.move_to(x, k + 9); c.line_to(x, 76); c.stroke(); c.arc(x, k, 8, 0, 6.3); c.stroke()
at(1)                                              # pictures floating over a window
rr(16, 20, 64, 56, 9); c.stroke()
for x, y in ((28, 32), (51, 32), (28, 51), (51, 51)): rr(x, y, 17, 13, 3); c.fill()
at(2)                                              # list with bullets
for y in (28, 48, 68): c.arc(23, y, 5.5, 0, 6.3); c.fill(); c.move_to(39, y); c.line_to(77, y); c.stroke()
at(3)                                              # photo
rr(16, 22, 64, 52, 9); c.stroke(); c.arc(35, 40, 5.5, 0, 6.3); c.fill()
c.move_to(20, 68); c.line_to(41, 52); c.line_to(52, 61); c.line_to(64, 47); c.line_to(76, 60); c.stroke()
at(4)                                              # keys
for y in (20, 52):
    for x in (14, 38, 62): rr(x + 3, y + 3, 14, 18, 4); c.stroke()
at(5)                                              # piano keys
rr(16, 20, 64, 56, 8); c.stroke()
for x in (37.5, 58.5): c.rectangle(x - 6, 22, 12, 30); c.fill(); c.move_to(x, 50); c.line_to(x, 74); c.stroke()
s.write_to_png(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Extensions', 'PluginPicker', 'icons.png'))
