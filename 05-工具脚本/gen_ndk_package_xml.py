# -*- coding: utf-8 -*-
"""
为手动解压的 Android NDK 生成 package.xml 元数据文件。
与 gen_package_xml.py 同逻辑，单独给 NDK 用（NDK 是 generic 类型包）。
"""
import os
import re
import xml.sax.saxutils as sx

REPO = r"D:\dev\repo23.xml"
SDK = r"D:\dev\android-sdk"

REPO_PATH = "ndk;28.2.13676358"
DEST_DIR = os.path.join(SDK, "ndk", "28.2.13676358")

data = open(REPO, encoding="utf-8", errors="ignore").read()

lic = re.search(r'<license id="android-sdk-license" type="text">(.*?)</license>', data, re.S)
LICENSE_TEXT_ESC = sx.escape(lic.group(1) if lic else "")

KEEP = ("type-details", "revision", "display-name", "uses-license", "dependencies")

HEADER = (
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<ns2:repository'
    ' xmlns:ns2="http://schemas.android.com/repository/android/common/02"'
    ' xmlns:ns3="http://schemas.android.com/repository/android/generic/02"'
    ' xmlns:ns4="http://schemas.android.com/sdk/android/repo/addon2/03"'
    ' xmlns:ns5="http://schemas.android.com/sdk/android/repo/repository2/03"'
    ' xmlns:ns6="http://schemas.android.com/sdk/android/repo/sys-img2/03"'
    ' xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\n'
)

m = re.search(r'<remotePackage path="%s">(.*?)</remotePackage>' % re.escape(REPO_PATH), data, re.S)
if not m:
    raise SystemExit("未在仓库清单找到: " + REPO_PATH)

body = re.sub(r'<archives>.*?</archives>', "", m.group(1), flags=re.S)

parts = []
for tag in KEEP:
    mm = re.search(r'(<%s\b.*?</%s>|<%s\b[^>]*/>)' % (tag, tag, tag), body, re.S)
    if mm:
        parts.append(mm.group(1).strip())

inner = "\n        ".join(parts)
inner = inner.replace('xsi:type="sdk:', 'xsi:type="ns5:')
inner = inner.replace('xsi:type="generic:', 'xsi:type="ns3:')
inner = re.sub(r"\n\s*", "\n        ", inner)

xml = (
    HEADER
    + '    <license id="android-sdk-license" type="text">%s</license>\n' % LICENSE_TEXT_ESC
    + '    <localPackage path="%s" obsolete="false">\n' % REPO_PATH
    + "        " + inner + "\n"
    + '        <channelRef ref="channel-0"/>\n'
    + "    </localPackage>\n"
    + "</ns2:repository>\n"
)

os.makedirs(DEST_DIR, exist_ok=True)
out = os.path.join(DEST_DIR, "package.xml")
with open(out, "w", encoding="utf-8") as f:
    f.write(xml)
print("OK  %s  ->  %s  (%d bytes)" % (REPO_PATH, out, len(xml)))
