# Ironloop

A personal iOS app: gym, meds, dues, a document vault and quick capture.

- Built and tested on GitHub Actions (`.github/workflows/build.yml`); UI tests attach screenshots of every screen.
- Every push to `main` publishes an **unsigned** IPA as a release; signing happens outside this repo.
- No personal data, keys or tokens live here. App data stays on the device or the owner's own server.

Project file is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen): `xcodegen generate`.
