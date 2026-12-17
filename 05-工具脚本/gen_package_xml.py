# -*- coding: utf-8 -*-
"""
为手动解压的 Android SDK 包生成 package.xml 元数据文件。
sdkmanager 正常安装时会写这个文件；我们手工解压 zip 所以缺它，
而 AGP / Gradle 依赖它来识别已安装的 SDK 包。
"""
import os
import re
import xml.sax.saxutils as sx

REPO = r"D:\dev\repo23.xml"
SDK = r"D:\dev\android-sdk"

# 包路径 -> (目标目录, 目录对应的 localPackage path)
TARGETS = [
    ("platforms;android-36", os.path.join(SDK, "platforms", "android-36"), "platforms;android-36"),
    ("build-tools;36.0.0",   os.path.join(SDK, "build-tools", "36.0.0"),   "build-tools;36.0.0"),
    ("platform-tools",       os.path.join(SDK, "platform-tools"),          "platform-tools"),
    ("cmdline-tools;23.0",   os.path.join(SDK, "cmdline-tools", "latest"), "cmdline-tools;23.0"),
]

data = open(REPO, encoding="utf-8", errors="ignore").read()

# 提取许可证文本
lic = re.search(r'<license id="android-sdk-license" type="text">(.*?)</license>', data, re.S)
LICENSE_TEXT = lic.group(1) if lic else ""
LICENSE_TEXT_ESC = sx.escape(LICENSE_TEXT)

# 需要保留的字段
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

for repo_path, dest_dir, local_path in TARGETS:
    m = re.search(
        r'<remotePackage path="%s">(.*?)</remotePackage>' % re.escape(repo_path),
        data, re.S,
    )
    if not m:
        print("  ❌ 未在仓库清单找到: %s" % repo_path)
        continue
    body = m.group(1)
    # 去掉 archives（下载信息，本地包不需要）
    body = re.sub(r'<archives>.*?</archives>', "", body, flags=re.S)

    # 只保留需要的顶层子元素
    parts = []
    for tag in KEEP:
        mm = re.search(r'(<%s\b.*?</%s>|<%s\b[^>]*/>)' % (tag, tag, tag), body, re.S)
        if mm:
            parts.append(mm.group(1).strip())

    # 统一命名空间前缀：sdk: -> ns5: , generic: -> ns3:
    inner = "\n        ".join(parts)
    inner = inner.replace('xsi:type="sdk:', 'xsi:type="ns5:')
    inner = inner.replace('xsi:type="generic:', 'xsi:type="ns3:')
    # 缩进
    inner = re.sub(r"\n\s*", "\n        ", inner)

    xml = (
        HEADER
        + '    <license id="android-sdk-license" type="text">%s</license>\n' % LICENSE_TEXT_ESC
        + '    <localPackage path="%s" obsolete="false">\n' % local_path
        + "        " + inner + "\n"
        + '        <channelRef ref="channel-0"/>\n'
        + "    </localPackage>\n"
        + "</ns2:repository>\n"
    )

    os.makedirs(dest_dir, exist_ok=True)
    out = os.path.join(dest_dir, "package.xml")
    with open(out, "w", encoding="utf-8") as f:
        f.write(xml)
    print("  ✅ %s  ->  %s  (%d 字节)" % (repo_path, out, len(xml)))
