# VibeWare licensing dependency

The HelpMe Windows project references this managed DLL in both architectures.
Rebuild it in the [VibeWare source repository](https://github.com/umbertotechnopreneur/vibeWare)
with `scripts/VibeWare.ps1 -Command licensing`. Copy the Authenticode-signed DLL
and its generated `VibeWare.Licensing.props` from `artifacts/licensing/`.
Record the new version and signed SHA-256 here.

| File | Version | SHA-256 |
| --- | --- | --- |
| `VibeWare.Licensing.dll` | 1.0.0 | `2072A650CE8AEF4597A07DF7F782F7F994ED08C468C77C9AA7F65BB6BFF87C38` |

The source is `src/VibeWare.Licensing` in VibeWare. The DLL is signed by
Open Source Developer Umberto Giacobbi and timestamped by Certum.
