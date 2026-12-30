#!/usr/bin/env python3
"""Minimal MPRIS player for the notch tests: fake_player.py TITLE ARTIST ART; a line on stdin
"title|artist" changes the track."""
import sys
from gi.repository import Gio, GLib

title, artist, art = (sys.argv[1:] + ["", "", ""])[:3]
XML = """<node><interface name='org.mpris.MediaPlayer2'><property name='Identity' type='s' access='read'/>
<property name='DesktopEntry' type='s' access='read'/><property name='CanQuit' type='b' access='read'/>
<property name='CanRaise' type='b' access='read'/><property name='HasTrackList' type='b' access='read'/>
<property name='SupportedUriSchemes' type='as' access='read'/><property name='SupportedMimeTypes' type='as' access='read'/></interface>
<interface name='org.mpris.MediaPlayer2.Player'><property name='PlaybackStatus' type='s' access='read'/>
<property name='Metadata' type='a{sv}' access='read'/><property name='CanControl' type='b' access='read'/>
<property name='CanPlay' type='b' access='read'/><property name='CanPause' type='b' access='read'/>
<property name='CanGoNext' type='b' access='read'/><property name='CanGoPrevious' type='b' access='read'/>
<property name='CanSeek' type='b' access='read'/><property name='Rate' type='d' access='read'/>
<property name='MinimumRate' type='d' access='read'/><property name='MaximumRate' type='d' access='read'/>
<property name='Volume' type='d' access='read'/><property name='Position' type='x' access='read'/>
<method name='PlayPause'/></interface></node>"""
n = 1


def meta():
    return GLib.Variant("a{sv}", {
        "mpris:trackid": GLib.Variant("o", f"/t/{n}"), "xesam:title": GLib.Variant("s", title),
        "xesam:artist": GLib.Variant("as", [artist]), "mpris:artUrl": GLib.Variant("s", art),
        "mpris:length": GLib.Variant("x", 200_000_000)})


def get(_c, _s, _p, _i, name):
    v = {"Identity": ("s", "Fake"), "DesktopEntry": ("s", "fakeplayer"), "PlaybackStatus": ("s", "Playing"),
         "SupportedUriSchemes": ("as", []), "SupportedMimeTypes": ("as", []), "Rate": ("d", 1.0),
         "MinimumRate": ("d", 1.0), "MaximumRate": ("d", 1.0), "Volume": ("d", 1.0), "Position": ("x", 0)}
    if name == "Metadata":
        return meta()
    return GLib.Variant(*v[name]) if name in v else GLib.Variant("b", name in ("CanControl", "CanPlay", "CanPause"))


bus = Gio.bus_get_sync(Gio.BusType.SESSION)
for iface in Gio.DBusNodeInfo.new_for_xml(XML).interfaces:
    bus.register_object("/org/mpris/MediaPlayer2", iface, lambda *a: a[-1].return_value(None), get, None)
Gio.bus_own_name_on_connection(bus, "org.mpris.MediaPlayer2.fakeplayer", 0, None, None)


def line(_ch, _cond):
    global title, artist, n
    s = sys.stdin.readline()
    if not s:
        loop.quit()
        return False
    title, artist = s.strip().split("|")
    n += 1
    bus.emit_signal(None, "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "PropertiesChanged",
                    GLib.Variant("(sa{sv}as)", ("org.mpris.MediaPlayer2.Player", {"Metadata": meta()}, [])))
    return True


GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, line)
loop = GLib.MainLoop()
loop.run()
