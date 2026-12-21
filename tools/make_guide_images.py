#!/usr/bin/env python3
"""Draws the pictures of the README update guide: docs/guide/<lang>-<step>.svg (FR and EN)."""
from pathlib import Path
from xml.sax.saxutils import escape

OUT = Path(__file__).resolve().parent.parent / "docs" / "guide"
GREEN, RED, BLUE, GREY, DARK = "#2da44e", "#cf222e", "#cce4ff", "#8c959f", "#24292f"
FONT = "font-family='Segoe UI,Helvetica,Arial,sans-serif'"

TEXT = {
    "fr": {
        "pick": "CELUI-CI", "no": "NON",
        "library": "BIBLIOTHÈQUE", "right_click": "clic droit",
        "menu": ["Jouer", "Ajouter aux favoris", "Gérer", "Propriétés..."],
        "submenu": ["Ajouter un raccourci", "Parcourir les fichiers locaux", "Désinstaller"],
        "downloads": "Téléchargements", "game": "Dossier du jeu",
        "newest": "le plus récent",
        "select": "tout", "copy": "copier", "paste": "coller",
        "replace_title": "Remplacer ou ignorer les fichiers",
        "replace": "Remplacer les fichiers dans la destination",
        "skip": "Ignorer ces fichiers", "each": "Choisir pour chaque fichier",
        "double_click": "double-clic", "any_key": "Appuyez sur une touche pour continuer...",
        "wrong": "Autre message ? Mauvais dossier : recommence à l'étape 3.",
        "smart_title": "Windows a protégé votre ordinateur",
        "more_info": "Informations complémentaires", "run_anyway": "Exécuter quand même",
        "if_blue": "Si ça s'affiche :",
    },
    "en": {
        "pick": "THIS ONE", "no": "NO",
        "library": "LIBRARY", "right_click": "right click",
        "menu": ["Play", "Add to Favorites", "Manage", "Properties..."],
        "submenu": ["Add desktop shortcut", "Browse local files", "Uninstall"],
        "downloads": "Downloads", "game": "Game folder",
        "newest": "the newest",
        "select": "all", "copy": "copy", "paste": "paste",
        "replace_title": "Replace or Skip Files",
        "replace": "Replace the files in the destination",
        "skip": "Skip these files", "each": "Let me decide for each file",
        "double_click": "double-click", "any_key": "Press any key to continue . . .",
        "wrong": "Another message? Wrong folder: start again at step 3.",
        "smart_title": "Windows protected your PC",
        "more_info": "More info", "run_anyway": "Run anyway",
        "if_blue": "If you see this:",
    },
}
ZIP = "Brotatogether-Relay-2.2.2.zip"


def t(x, y, s, size=15, fill=DARK, weight="normal", anchor="start"):
    return (f"<text x='{x}' y='{y}' {FONT} font-size='{size}' fill='{fill}' font-weight='{weight}' "
            f"text-anchor='{anchor}'>{escape(s)}</text>")


def r(x, y, w, h, fill="#fff", stroke=GREY, sw=1.5, rx=6):
    return f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='{rx}' fill='{fill}' stroke='{stroke}' stroke-width='{sw}'/>"


def tick(x, y, color=GREEN):
    return f"<path d='M{x} {y} l7 8 l14 -16' fill='none' stroke='{color}' stroke-width='5' stroke-linecap='round'/>"


def cross(x, y, color=RED):
    return (f"<path d='M{x} {y} l14 14 M{x + 14} {y} l-14 14' stroke='{color}' stroke-width='4' "
            "stroke-linecap='round'/>")


def arrow(x1, y1, x2, y2, color=GREEN):
    return (f"<line x1='{x1}' y1='{y1}' x2='{x2}' y2='{y2}' stroke='{color}' stroke-width='4' "
            f"marker-end='url(#head)'/>")


def key(x, y, label):
    return r(x, y, 44, 34, "#f6f8fa", DARK, 2, 5) + t(x + 22, y + 23, label, 15, DARK, "bold", "middle")


def zip_icon(x, y):
    return (r(x, y, 18, 22, "#f2cc60", "#9a6700", 1.5, 2)
            + f"<line x1='{x + 9}' y1='{y + 2}' x2='{x + 9}' y2='{y + 14}' stroke='#9a6700' stroke-dasharray='2 2'/>")


def gear(cx, cy):
    teeth = "".join(f"<rect x='{cx - 4}' y='{cy - 17}' width='8' height='8' fill='#57606a' "
                    f"transform='rotate({a} {cx} {cy})'/>" for a in range(0, 360, 45))
    return teeth + f"<circle cx='{cx}' cy='{cy}' r='12' fill='#57606a'/><circle cx='{cx}' cy='{cy}' r='5' fill='#fff'/>"


def svg(w, h, body):
    return (f"<svg xmlns='http://www.w3.org/2000/svg' width='{w}' height='{h}' viewBox='0 0 {w} {h}'>"
            "<defs><marker id='head' markerWidth='8' markerHeight='8' refX='5' refY='4' orient='auto'>"
            f"<path d='M0 0 L8 4 L0 8 z' fill='{GREEN}'/></marker></defs>"
            + r(1, 1, w - 2, h - 2, "#fff", "#d0d7de", 2, 12) + body + "</svg>")


def download(L):
    b = t(30, 40, "Assets", 20, DARK, "bold")
    b += r(30, 58, 420, 40, "#dafbe1", GREEN, 3) + zip_icon(44, 67) + t(72, 84, ZIP, 16, "#0969da", "bold")
    b += tick(468, 80) + t(500, 85, L["pick"], 18, GREEN, "bold")
    for i, name in enumerate(["Source code (zip)", "Source code (tar.gz)"]):
        y = 110 + i * 44
        b += r(30, y, 420, 36, "#f6f8fa", "#d0d7de") + t(72, y + 24, name, 15, GREY)
        b += cross(470, y + 11) + t(500, y + 24, L["no"], 18, RED, "bold")
    return svg(620, 210, b)


def steam(L):
    b = r(20, 20, 200, 230, "#1b2838", "#1b2838", 1, 4) + t(34, 46, L["library"], 13, "#8f98a0", "bold")
    b += r(28, 64, 184, 30, "#3d6c8d", "#66c0f4", 2, 3) + t(58, 85, "Brotato", 16, "#fff", "bold")
    b += t(120, 125, L["right_click"], 15, "#66c0f4", "bold", "middle")
    b += r(232, 60, 200, 4 * 32 + 8, "#3d4450", "#3d4450", 1, 3)
    for i, item in enumerate(L["menu"]):
        y = 64 + i * 32
        if i == 2:
            b += r(236, y, 192, 30, "#66c0f4", "#66c0f4", 1, 2) + t(416, y + 21, "▸", 15, DARK, "bold")
        b += t(246, y + 21, item, 15, DARK if i == 2 else "#dcdedf", "bold" if i == 2 else "normal")
    b += r(442, 124, 250, 3 * 32 + 8, "#3d4450", "#3d4450", 1, 3)
    for i, item in enumerate(L["submenu"]):
        y = 128 + i * 32
        if i == 1:
            b += r(446, y, 242, 30, "#66c0f4", GREEN, 3, 2)
        b += t(456, y + 21, item, 15, DARK if i == 1 else "#dcdedf", "bold" if i == 1 else "normal")
    b += tick(700, 156)
    b += "".join(f"<circle cx='{x}' cy='{y}' r='13' fill='{GREEN}'/>" + t(x, y + 5, str(n), 15, "#fff", "bold", "middle")
                 for n, (x, y) in enumerate([(40, 79), (226, 143), (436, 159)], 1))
    return svg(740, 270, b)


def copy_paste(L):
    files = ["mods", "install-windows", "override.cfg", "brotatogether_loader.gd", "README.txt"]
    b = r(20, 20, 300, 250) + t(34, 46, L["downloads"], 15, GREY, "bold")
    b += r(30, 58, 280, 30, "#dafbe1", GREEN, 2, 4) + zip_icon(38, 62) + t(64, 79, ZIP, 13, DARK, "bold")
    b += t(170, 104, "↑ " + L["newest"], 13, GREEN, "bold", "middle")
    for i, f in enumerate(files):
        y = 114 + i * 28
        b += r(40, y, 260, 24, BLUE, "#54aeff", 1, 3) + t(50, y + 17, f, 13)
    b += key(360, 70, "Ctrl") + t(412, 93, "+", 18, DARK, "bold") + key(424, 70, "A") + t(476, 93, L["select"], 14, GREY)
    b += key(360, 118, "Ctrl") + t(412, 141, "+", 18, DARK, "bold") + key(424, 118, "C") + t(476, 141, L["copy"], 14, GREY)
    b += arrow(360, 190, 560, 190)
    b += key(380, 206, "Ctrl") + t(432, 229, "+", 18, DARK, "bold") + key(444, 206, "V") + t(496, 229, L["paste"], 14, GREY)
    b += r(590, 20, 230, 250) + t(604, 46, L["game"], 15, GREY, "bold")
    for i, f in enumerate(["Brotato.exe", "mods", "..."]):
        b += t(612, 80 + i * 28, f, 14, DARK, "bold" if i == 0 else "normal")
    return svg(840, 290, b)


def replace(L):
    b = r(20, 20, 520, 210, "#f6f8fa") + t(40, 54, L["replace_title"], 18, DARK, "bold")
    b += r(40, 76, 440, 44, "#dafbe1", GREEN, 3) + tick(52, 98) + t(84, 104, L["replace"], 16, DARK, "bold")
    b += t(84, 152, L["skip"], 15, GREY) + t(84, 192, L["each"], 15, GREY)
    b += arrow(530, 98, 488, 98)
    return svg(560, 250, b)


def install(L):
    b = gear(70, 70) + t(70, 115, "install-windows", 14, DARK, "bold", "middle")
    b += t(70, 140, L["double_click"], 14, GREEN, "bold", "middle") + arrow(150, 70, 210, 70)
    b += r(220, 24, 480, 100, "#0c0c0c", "#444", 2, 4)
    b += t(236, 58, "Brotatogether Relay installed.", 16, "#f0f0f0", "bold") + t(236, 88, L["any_key"], 14, "#cccccc")
    b += tick(712, 66)
    b += t(220, 156, L["wrong"], 14, RED, "bold")
    b += t(20, 200, L["if_blue"], 15, DARK, "bold")
    b += r(20, 212, 680, 92, "#0078d4", "#0078d4", 1, 4) + t(36, 240, L["smart_title"], 17, "#fff", "bold")
    b += t(50, 270, L["more_info"], 15, "#fff", "bold")
    b += "<circle cx='30' cy='265' r='11' fill='#fff'/>" + t(30, 270, "1", 14, "#0078d4", "bold", "middle")
    b += r(440, 252, 220, 36, "#fff", "#fff", 1, 3) + t(550, 276, L["run_anyway"], 15, "#0078d4", "bold", "middle")
    b += "<circle cx='430' cy='270' r='11' fill='#fff'/>" + t(430, 275, "2", 14, "#0078d4", "bold", "middle")
    return svg(760, 320, b)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for lang, L in TEXT.items():
        for n, draw in [(2, download), (3, steam), (4, copy_paste), (5, replace), (6, install)]:
            (OUT / f"{lang}-{n}.svg").write_text(draw(L), encoding="utf-8")


if __name__ == "__main__":
    main()
