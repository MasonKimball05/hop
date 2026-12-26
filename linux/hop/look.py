"""How Hop looks: the same themes as on the Mac, and the pieces its pages are made of."""

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Gdk, Graphene, Gsk, Gtk, Pango  # noqa: E402

# Its two colors, and the one things you choose are drawn in.
THEMES = {
    "sunset": ("Sunset", "#ff9e33", "#f54278", "#ff734d"),
    "ocean": ("Ocean", "#1a9eff", "#1accbf", "#298cff"),
    "forest": ("Forest", "#33bf66", "#0d8c8c", "#2eb873"),
    "grape": ("Grape", "#b073ff", "#5c45ed", "#9961ff"),
    "rose": ("Rose", "#ff739e", "#e64073", "#ff548c"),
    "midnight": ("Midnight", "#5a68e8", "#40267a", "#7385ff"),
}


def css(theme):
    _, first, last, accent = THEMES.get(theme, THEMES["sunset"])
    return f"""
@define-color accent_bg_color {accent};
@define-color accent_color {accent};
window.hop {{ background-image: linear-gradient(135deg, alpha({first}, .20), alpha({last}, .10) 45%, transparent 80%); }}
.hop headerbar {{ background: transparent; box-shadow: none; }}
.hop-search {{ font-size: 1.25em; min-height: 48px; border-radius: 15px; background: alpha(currentColor, .08); }}
.hop-card {{ background: alpha(currentColor, .065); border-radius: 16px; padding: 12px 14px; }}
button.hop-card {{ box-shadow: none; font-weight: normal; }}
button.hop-card:hover {{ background: alpha(currentColor, .11); }}
button.hop-card:active {{ background: alpha(currentColor, .16); }}
button.hop-tile {{ padding: 12px 6px 10px; }}
button.hop-tile image {{ color: {accent}; }}
.hop-section {{ font-size: .85em; font-weight: 700; opacity: .6; }}
.hop-big {{ font-size: 1.45em; font-weight: 700; font-feature-settings: "tnum"; }}
.hop-clock {{ font-size: 4em; font-weight: 300; font-feature-settings: "tnum"; }}
.hop-small {{ font-size: .85em; }}
.hop-value {{ font-weight: 600; font-feature-settings: "tnum"; }}
.hop-bad {{ color: @warning_color; }}
.hop-dot {{ min-width: 8px; min-height: 8px; border-radius: 4px; background: alpha(currentColor, .3); }}
.hop-dot.on {{ background: #2ec27e; }}
.hop-list {{ background: transparent; }}
.hop-list > row {{ border-radius: 12px; margin-bottom: 2px; }}
.hop-list > row:selected {{ background: alpha({accent}, .26); color: inherit; }}
.hop-offer {{ background-image: linear-gradient(100deg, alpha({first}, .55), alpha({last}, .55)); }}
.hop-swatch {{ min-width: 52px; min-height: 36px; border-radius: 12px; padding: 0; }}
.hop-swatch:checked {{ outline: 3px solid {accent}; outline-offset: 2px; }}
""" + "".join(f".hop-swatch.{key} {{ background: linear-gradient(135deg, {one}, {two}); }}\n" for key, (_, one, two, _a) in THEMES.items())


def rgba(text):
    color = Gdk.RGBA()
    color.parse(text)
    return color


def label(text, *styles, x=0.0, lines=1, middle=False):
    made = Gtk.Label(label=text, xalign=x, ellipsize=Pango.EllipsizeMode.MIDDLE if middle else Pango.EllipsizeMode.END)
    if lines != 1:
        made.set_ellipsize(Pango.EllipsizeMode.NONE)
        made.set_wrap(True)
    for style in styles:
        made.add_css_class(style)
    return made


def box(*parts, across=False, space=8, **options):
    made = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL if across else Gtk.Orientation.VERTICAL, spacing=space, **options)
    for part in parts:
        made.append(part)
    return made


def image(icon, size):
    made = Gtk.Image.new_from_icon_name(icon) if isinstance(icon, str) else Gtk.Image.new_from_gicon(icon)
    made.set_pixel_size(size)
    return made


def button(text, act, *styles, icon=None, tip=None):
    made = Gtk.Button(icon_name=icon) if icon else Gtk.Button(label=text)
    if tip or icon:
        made.set_tooltip_text(tip or text)
        made.update_property([Gtk.AccessibleProperty.LABEL], [tip or text])
    for style in styles:
        made.add_css_class(style)
    made.connect("clicked", lambda _: act())
    return made


def dot(is_on):
    made = Gtk.Box(valign=Gtk.Align.CENTER, halign=Gtk.Align.CENTER)
    made.add_css_class("hop-dot")
    if is_on:
        made.add_css_class("on")
    return made


def tile(title, icon, act, detail=""):
    inside = box(image(icon, 24), label(title, x=0.5), space=6)
    if detail:
        inside.append(label(detail, "hop-small", "dim-label", x=0.5))
    made = Gtk.Button(child=inside, hexpand=True)
    made.add_css_class("hop-card")
    made.add_css_class("hop-tile")
    made.update_property([Gtk.AccessibleProperty.LABEL], [title])
    made.connect("clicked", lambda _: act())
    return made


class Graph(Gtk.Widget):
    """The last two minutes of a share from 0 to 1, in the theme's colors."""

    MOST = 60

    def __init__(self):
        super().__init__(height_request=30, hexpand=True)
        self.values, self.colors = [], (rgba("#ff9e33"), rgba("#f54278"))

    def add(self, value):
        self.values = (self.values + [min(max(value, 0), 1)])[-self.MOST:]
        self.queue_draw()

    def do_snapshot(self, snapshot):
        width, height = self.get_width(), self.get_height()
        if len(self.values) < 2 or width < 1:
            return
        step = width / (self.MOST - 1)
        points = [(width - (len(self.values) - 1 - i) * step, 2 + (height - 4) * (1 - value)) for i, value in enumerate(self.values)]
        line, under = Gsk.PathBuilder(), Gsk.PathBuilder()
        line.move_to(*points[0])
        under.move_to(points[0][0], height)
        for point in points:
            line.line_to(*point)
            under.line_to(*point)
        under.line_to(width, height)
        under.close()
        first, last = self.colors
        top, bottom = last.copy(), last.copy()
        top.alpha, bottom.alpha = 0.35, 0.02
        whole = Graphene.Rect().init(0, 0, width, height)
        self._paint(snapshot, whole, (0, height), (top, bottom), lambda: snapshot.push_fill(under.to_path(), Gsk.FillRule.WINDING))
        stroke = Gsk.Stroke.new(2)
        stroke.set_line_join(Gsk.LineJoin.ROUND)
        self._paint(snapshot, whole, (width, 0), (first, last), lambda: snapshot.push_stroke(line.to_path(), stroke))

    @staticmethod
    def _paint(snapshot, whole, end, colors, push):
        stops = []
        for offset, color in enumerate(colors):
            stop = Gsk.ColorStop()
            stop.offset, stop.color = offset, color
            stops.append(stop)
        push()
        snapshot.append_linear_gradient(whole, Graphene.Point().init(0, 0), Graphene.Point().init(*end), stops)
        snapshot.pop()


class Stat(Gtk.Button):
    """A number with where it's been, or how full it is."""

    def __init__(self, title, act, graph=True):
        self.value = label("–", "hop-big")
        self.detail = label("", "hop-small", "dim-label")
        self.graph = Graph() if graph else None
        self.bar = None if graph else Gtk.ProgressBar(valign=Gtk.Align.CENTER, margin_top=13, margin_bottom=13)
        super().__init__(child=box(label(title, "hop-small", "dim-label"), self.value, self.graph or self.bar, self.detail, space=3), hexpand=True)
        self.add_css_class("hop-card")
        self.connect("clicked", lambda _: act())

    def show(self, value, share, detail=""):
        self.value.set_text(value)
        self.detail.set_text(detail)
        if self.graph and share is not None:
            self.graph.add(share)
        elif self.bar and share is not None:
            self.bar.set_fraction(min(max(share, 0), 1))
