"""Counts every copy box in docs/STORE_PAGE.md against the store's limit.

python3 backend/scripts/check_store_page.py          # says what is wrong
python3 backend/scripts/check_store_page.py --write  # puts the counts in the headings
"""

import re
import sys
from pathlib import Path

PAGE = Path(__file__).resolve().parents[2] / "docs" / "STORE_PAGE.md"
BOX = re.compile(
    r"(\*\*(?P<name>[^*]+)\*\* \()(?P<used>[\d,]+)(?P<rest> / (?P<limit>[\d,]+)[^\n]*\n\n```\n(?P<text>.*?)\n```)", re.S
)


def number(text: str) -> int:
    return int(text.replace(",", ""))


def main() -> int:
    page = PAGE.read_text()
    wrong = 0

    def count(box: re.Match[str]) -> str:
        nonlocal wrong
        name, text = box["name"], box["text"]
        # Apple counts keywords in bytes and everything else in characters.
        used, limit = len(text.encode()) if name == "Keywords" else len(text), number(box["limit"])
        over, stale = used > limit, used != number(box["used"])
        wrong += over or (stale and "--write" not in sys.argv)
        print(
            f"{name:18} {used:>5} / {limit}{'  TOO LONG' if over else ''}{'  heading says ' + box['used'] if stale else ''}"
        )
        return f"{box[1]}{used:,}{box['rest']}"

    written = BOX.sub(count, page)
    if "--write" in sys.argv:
        PAGE.write_text(written)
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
