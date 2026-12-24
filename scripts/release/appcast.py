# SPDX-FileCopyrightText: 2026 The MONO contributors
# SPDX-License-Identifier: GPL-3.0-or-later

"""Adds one version to an appcast. Called by appcast.sh, which signs the result.

Refuses what would break an update: a build that does not grow, a version that
goes back, a file outside HTTPS. Reads and writes nothing but the given files.
"""
import argparse, os, re, sys
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
def s(name): return "{%s}%s" % (SPARKLE, name)

def order(version):
    """The order of semantic versions, as ReleaseVersion.swift."""
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.]+))?", version)
    if not m: sys.exit("not a version: " + version)
    names = m.group(4).split(".") if m.group(4) else None
    candidate = [(0, int(n), "") if n.isdigit() else (1, 0, n) for n in names or []]
    return ([int(m.group(i)) for i in (1, 2, 3)], names is None, candidate)

p = argparse.ArgumentParser()
for name in "feed bundle title link version build minimum url length signature date channel notes".split():
    p.add_argument("--" + name, required=True)
a = p.parse_args()

if not re.fullmatch(r"[1-9]\d*", a.build): sys.exit("the build is a whole number: " + a.build)
if not re.match(r"https://|http://127\.0\.0\.1[:/]", a.url): sys.exit("the address of the file must be https")
if a.channel == "stable" and "-" in a.version: sys.exit("%s is a test version: it belongs to the beta channel" % a.version)
order(a.version)

if os.path.exists(a.feed):
    root = ET.parse(a.feed).getroot()
    channel = root.find("channel")
    if channel is None: sys.exit("%s is not an appcast" % a.feed)
    known = [e.text.strip() for e in channel.findall(s("bundleIdentifier"))]
    if known != [a.bundle]: sys.exit("this feed is for %s, not for %s" % (known, a.bundle))
else:
    root = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = a.title
    ET.SubElement(channel, "link").text = a.link
    ET.SubElement(channel, s("bundleIdentifier")).text = a.bundle

for item in channel.findall("item"):
    build, version = item.findtext(s("version")), item.findtext(s("shortVersionString"))
    if int(a.build) <= int(build): sys.exit("build %s is not above build %s, already published" % (a.build, build))
    if order(a.version) <= order(version): sys.exit("version %s is not after %s, already published" % (a.version, version))

item = ET.Element("item")
ET.SubElement(item, "title").text = "%s %s" % (a.title, a.version)
ET.SubElement(item, "pubDate").text = a.date
ET.SubElement(item, s("version")).text = a.build
ET.SubElement(item, s("shortVersionString")).text = a.version
ET.SubElement(item, s("minimumSystemVersion")).text = a.minimum
if a.channel == "beta": ET.SubElement(item, s("channel")).text = "beta"
# Text, inside the signed feed: no page to fetch, no HTML to show.
with open(a.notes, encoding="utf-8") as f: notes = f.read().strip()
if not notes: sys.exit("the notes are empty")
if len(notes) > 20000: sys.exit("the notes are longer than MONO shows")
ET.SubElement(item, "description", {s("format"): "markdown"}).text = notes
ET.SubElement(item, "enclosure", {
    "url": a.url, "length": a.length, "type": "application/octet-stream", s("edSignature"): a.signature,
})
first = next((i for i, e in enumerate(channel) if e.tag == "item"), len(channel))
channel.insert(first, item)
ET.indent(root, "  ")
ET.ElementTree(root).write(a.feed, encoding="utf-8", xml_declaration=True)
with open(a.feed, "a") as f: f.write("\n")
