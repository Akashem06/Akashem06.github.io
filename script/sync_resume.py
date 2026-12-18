"""Sync the resume and portfolio package from AKSuite/resume into the site.

Reads the current term from ../resume/current_term.txt, then writes, all tracked in git:
  assets/resume/AryanKashem_Package.pdf     resume + portfolio, the main download
  assets/resume/AryanKashem_Resume.pdf      resume only, one page
  assets/resume/page-<n>.webp               each package page at 1700px wide (lightbox)
  assets/resume/page-<n>-900.webp           same page at 900px wide (on-page sheet)
  _data/resume.json                         page list, link hotspots and page text for /resume/

Uses PyMuPDF and Pillow from the resume folder's venv, so run it after export.bat:

  ..\\resume\\.venv\\Scripts\\python script\\sync_resume.py
"""

from __future__ import annotations

import datetime as dt
import json
import shutil
import sys
from pathlib import Path

import pymupdf
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
RESUME_DIR = ROOT.parent / "resume"  # AKSuite/resume, the Word masters + exports
OUT = ROOT / "assets" / "resume"  # served PDFs and page images
DATA = ROOT / "_data" / "resume.json"  # read by resume.html

PACKAGE = "AryanKashem_Package.pdf"  # resume + portfolio, merged by export.py
RESUME = "AryanKashem_Resume.pdf"  # resume only
WIDTHS = (1700, 900)  # page image widths, full then on-page
QUALITY = 82  # WebP quality, text stays crisp at this level
LINK_GAP = 8  # PDF points, merge same-URL rects closer than this (icon + label)


def term_dir() -> Path:
    """Return the current term's export folder."""
    term = (RESUME_DIR / "current_term.txt").read_text(encoding="utf-8").strip()
    folder = RESUME_DIR / "terms" / term
    for name in (PACKAGE, RESUME):
        if not (folder / name).is_file():
            sys.exit(f"Missing {folder / name}, run export.bat first")
    return folder


def merge_links(page: pymupdf.Page) -> list[dict]:
    """Collect a page's web links as rects, joining pieces of the same link."""
    rects: list[tuple[str, pymupdf.Rect]] = []
    for link in page.get_links():
        uri = link.get("uri", "")
        # Skip mailto, the site never ships the email address as plain text
        if not uri.startswith("http"):
            continue
        r = pymupdf.Rect(link["from"])
        for i, (u, prev) in enumerate(rects):
            same_row = abs(prev.y0 - r.y0) < 2
            if u == uri and same_row and r.x0 - prev.x1 < LINK_GAP:
                rects[i] = (u, prev | r)
                break
        else:
            rects.append((uri, r))

    w, h = page.rect.width, page.rect.height
    return [
        {
            "href": uri,
            "x": round(100 * r.x0 / w, 2),
            "y": round(100 * r.y0 / h, 2),
            "w": round(100 * r.width / w, 2),
            "h": round(100 * r.height / h, 2),
        }
        for uri, r in rects
    ]


def render(page: pymupdf.Page, n: int) -> tuple[int, int]:
    """Render one page to WebP at each width, return the full size."""
    zoom = WIDTHS[0] / page.rect.width
    pix = page.get_pixmap(matrix=pymupdf.Matrix(zoom, zoom), alpha=False)
    img = Image.frombytes("RGB", (pix.width, pix.height), pix.samples)
    for width in WIDTHS:
        out = img if width == img.width else img.resize(
            (width, round(img.height * width / img.width)), Image.LANCZOS
        )
        suffix = "" if width == WIDTHS[0] else f"-{width}"
        out.save(OUT / f"page-{n}{suffix}.webp", "WEBP", quality=QUALITY, method=6)
    return img.width, img.height


def main() -> None:
    src = term_dir()
    OUT.mkdir(parents=True, exist_ok=True)

    # Step 1, copy the PDFs and drop stale page images from a longer package
    for name in (PACKAGE, RESUME):
        shutil.copy2(src / name, OUT / name)
    for old in OUT.glob("page-*.webp"):
        old.unlink()

    # Step 2, render every package page, resume pages first then the portfolio
    resume_pages = pymupdf.open(src / RESUME).page_count
    pages = []
    with pymupdf.open(src / PACKAGE) as doc:
        for i, page in enumerate(doc, start=1):
            w, h = render(page, i)
            pages.append({
                "n": i,
                "part": "resume" if i <= resume_pages else "portfolio",
                "w": w,
                "h": h,
                "links": merge_links(page),
                "text": " ".join(page.get_text().split()),
            })

    # Step 3, write the data file the page reads
    updated = dt.date.fromtimestamp((src / PACKAGE).stat().st_mtime)
    data = {
        "term": src.name,
        "updated": updated.isoformat(),
        "package": f"/assets/resume/{PACKAGE}",
        "package_kb": round((OUT / PACKAGE).stat().st_size / 1024),
        "resume": f"/assets/resume/{RESUME}",
        "resume_pages": resume_pages,
        "pages": pages,
    }
    DATA.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Synced {src.name}, {len(pages)} pages, updated {updated}")


if __name__ == "__main__":
    main()
