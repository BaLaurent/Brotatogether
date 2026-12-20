#!/usr/bin/env python3
"""Build dist/Pasha-Brotatogether.zip in the layout ModLoader expects (mods-unpacked/<id>/...)."""
import json
import pathlib
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "Pasha-Brotatogether"
OUT = ROOT / "dist" / "Pasha-Brotatogether.zip"
PREFIX = "mods-unpacked/Pasha-Brotatogether/"


def wanted(path: pathlib.Path) -> bool:
    rel = path.relative_to(MOD)
    if path.suffix == ".import":
        return False
    return not any(part.startswith(".git") for part in rel.parts)


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    files = sorted(p for p in MOD.rglob("*") if p.is_file() and wanted(p))
    with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in files:
            zf.write(path, PREFIX + path.relative_to(MOD).as_posix())
    version = json.loads((MOD / "manifest.json").read_text())["version_number"]
    print(f"{OUT}: {len(files)} entries, version {version}")


if __name__ == "__main__":
    main()
