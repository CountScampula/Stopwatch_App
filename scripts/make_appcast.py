#!/usr/bin/env python3
"""Signiert die DMG mit dem Sparkle-EdDSA-Schlüssel und schreibt appcast.xml.

Aufruf:  make_appcast.py <version> <tag> <dmg> <notes.md> <ausgabe.xml>
Der private Schlüssel (Base64, 32-Byte-Seed) kommt aus der Umgebungsvariable
SPARKLE_PRIVATE_KEY (GitHub-Secret).
"""
import base64
import html
import os
import sys
from datetime import datetime, timezone
from email.utils import format_datetime

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

REPO = "CountScampula/Stopwatch_App"
MIN_MACOS = "12.0"


def main() -> None:
    version, tag, dmg_path, notes_path, out_path = sys.argv[1:6]

    key_b64 = os.environ.get("SPARKLE_PRIVATE_KEY", "").strip()
    if not key_b64:
        sys.exit("SPARKLE_PRIVATE_KEY fehlt")
    raw = base64.b64decode(key_b64)
    key = Ed25519PrivateKey.from_private_bytes(raw[:32])

    data = open(dmg_path, "rb").read()
    signature = base64.b64encode(key.sign(data)).decode()

    notes = open(notes_path, encoding="utf-8").read().strip()
    notes_html = "<ul>" + "".join(
        f"<li>{html.escape(line.lstrip('- ').strip())}</li>"
        for line in notes.splitlines() if line.strip()
    ) + "</ul>"

    url = f"https://github.com/{REPO}/releases/download/{tag}/{os.path.basename(dmg_path)}"
    pub_date = format_datetime(datetime.now(timezone.utc))

    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Stoppuhr</title>
    <link>https://github.com/{REPO}</link>
    <language>de</language>
    <item>
      <title>Version {version}</title>
      <pubDate>{pub_date}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{MIN_MACOS}</sparkle:minimumSystemVersion>
      <description><![CDATA[{notes_html}]]></description>
      <enclosure url="{url}"
                 length="{len(data)}"
                 type="application/octet-stream"
                 sparkle:edSignature="{signature}" />
    </item>
  </channel>
</rss>
"""
    open(out_path, "w", encoding="utf-8").write(xml)
    print(f"appcast.xml für {version} geschrieben ({len(data)} Bytes signiert)")


if __name__ == "__main__":
    main()
