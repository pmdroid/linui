"""Rewrites apollo-ios-codegen's Package.swift to use the Linux shims in Scripts/codegen-linux/Shims."""

import re
import sys


def replace_once(text: str, old: str, new: str) -> str:
    if old not in text:
        sys.exit(f"patch_package.py: expected text not found: {old!r}")
    return text.replace(old, new, 1)


path = sys.argv[1]
text = open(path, encoding="utf-8").read()

text = replace_once(
    text,
    '  dependencies: [\n',
    '  dependencies: [\n'
    '    .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.2.0"),\n',
)
text, removed = re.subn(
    r'\s*\.package\(\s*url: "https://github.com/mattt/InflectorKit",\s*\.upToNextMajor\(from: "[^"]+"\)\),',
    "",
    text,
)
if removed != 1:
    sys.exit("patch_package.py: InflectorKit package dependency not found")
text = replace_once(
    text,
    '.product(name: "InflectorKit", package: "InflectorKit")',
    '"InflectorKit",\n        .product(name: "Crypto", package: "swift-crypto")',
)
text = replace_once(
    text,
    '      name: "GraphQLCompiler",\n      dependencies: [\n',
    '      name: "GraphQLCompiler",\n      dependencies: [\n        "JavaScriptCore",\n',
)
text = replace_once(
    text,
    "  targets: [\n",
    "  targets: [\n"
    '    .target(name: "InflectorKit", swiftSettings: [.swiftLanguageMode(.v6)]),\n'
    '    .systemLibrary(name: "CJavaScriptCore", pkgConfig: "javascriptcoregtk-4.1"),\n'
    '    .target(\n'
    '      name: "JavaScriptCore",\n'
    '      dependencies: ["CJavaScriptCore"],\n'
    '      swiftSettings: [.swiftLanguageMode(.v6)]\n'
    '    ),\n',
)

open(path, "w", encoding="utf-8").write(text)
