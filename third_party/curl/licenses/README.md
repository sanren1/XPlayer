# curl 8.22.0 license and provenance

The selected source is the official curl 8.22.0 release, tag `curl-8_22_0`.
The release archive contains the authoritative `COPYING` file. It is not copied
into the application and is not treated as proof of the final binary closure.

- Source: <https://curl.se/download/curl-8.22.0.tar.xz>
- Signature: <https://curl.se/download/curl-8.22.0.tar.xz.asc>
- Upstream license file: <https://raw.githubusercontent.com/curl/curl/curl-8_22_0/COPYING>
- License identifier used by upstream: `curl` (MIT/X derivative)
- Release signing key: `27ED EAF2 2F3A BCEB 50DB 9A12 5CC9 08FD B71E 12C2`

This batch has no TLS backend, compression library, IDN library, SSH library,
or other third-party runtime dependency. The final static link must be audited
again before application integration; system libc/resolver/socket symbols are
platform dependencies, not bundled third-party libraries.
