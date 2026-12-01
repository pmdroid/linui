# Swift toolchain plus WebKitGTK's JavaScriptCore C API, used to build and run apollo-ios-cli on Linux.
FROM swift:6.4.3-noble
RUN apt-get update \
 && apt-get install -y --no-install-recommends libjavascriptcoregtk-4.1-dev pkg-config \
 && rm -rf /var/lib/apt/lists/*
