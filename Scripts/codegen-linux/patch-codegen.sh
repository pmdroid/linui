#!/usr/bin/env bash
# Patches an apollo-ios-codegen checkout in place so it builds and runs on Linux. Each change swaps
# an Apple-only API for an equivalent or matches macOS behaviour; none changes what is generated.
set -euo pipefail

checkout="$1"
here="$(cd "$(dirname "$0")" && pwd)"
lib="${checkout}/Sources/ApolloCodegenLib"

# Applies a sed expression and fails if the file does not contain the expected text, so a new
# Apollo version cannot silently skip a patch.
patch_file() {
  local file="$1" expected="$2" expression="$3"
  if ! grep -qF -- "${expected}" "${file}"; then
    echo "patch-codegen.sh: '${expected}' not found in ${file}" >&2
    exit 1
  fi
  sed -i "${expression}" "${file}"
}

# JavaScriptCore (Objective-C API) and InflectorKit (Objective-C) become Swift targets.
for module in CJavaScriptCore JavaScriptCore InflectorKit; do
  rm -rf "${checkout}/Sources/${module}"
  cp -R "${here}/Shims/${module}" "${checkout}/Sources/${module}"
done
python3 "${here}/patch_package.py" "${checkout}/Package.swift"

# Swift on Linux has no Objective-C runtime.
patch_file "${checkout}/Sources/GraphQLCompiler/JavaScriptBridge.swift" \
  "@objc public var debugDescription" \
  's/  @objc public var debugDescription/  public var debugDescription/'

# CryptoKit is Apple-only; swift-crypto has the same SHA256 API.
patch_file "${lib}/OperationIdentifierFactory.swift" "import CryptoKit" 's/^import CryptoKit$/import Crypto/'

# The generator itself is fenced to macOS.
for file in "${lib}/ApolloCodegen.swift" "${lib}/ApolloSchemaDownloader.swift"; do
  patch_file "${file}" "#if os(macOS)" 's/^#if os(macOS)$/#if os(macOS) || os(Linux)/'
done

# glibc's glob_t has no gl_matchc; gl_pathc is the match count when GLOB_DOOFFS is unset.
patch_file "${lib}/Glob.swift" "globT.gl_matchc" 's/globT\.gl_matchc/globT.gl_pathc/'
# With GLOB_ERR, glibc aborts when a searched directory does not exist (for example the output
# folder on a first run). macOS returns no match there, so drop the flag to get the same result.
patch_file "${lib}/Glob.swift" "GLOB_ERR | GLOB_MARK" 's/private let flags = GLOB_ERR | GLOB_MARK/private let flags = GLOB_MARK/'

# Custom scalar files are "renamed" onto their own path on every run. macOS treats that as a
# no-op; Linux Foundation fails with "file exists". Skip the self-rename.
patch_file "${lib}/FileManager+Apollo.swift" \
  "guard doesFileExist(atPath: oldPath) else { return }" \
  's/guard doesFileExist(atPath: oldPath) else { return }/guard oldPath != newPath, doesFileExist(atPath: oldPath) else { return }/'

# URLSession lives in FoundationNetworking on Linux.
for file in "${lib}/URLDownloader.swift" "${lib}/ApolloSchemaDownloader.swift"; do
  patch_file "${file}" "import Foundation" \
    '0,/^import Foundation$/s//import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif/'
done
