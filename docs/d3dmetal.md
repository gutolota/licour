# Optional D3DMetal evaluation package (0.3.0)

Licour source is MIT. This **non-commercial** Mac distribution includes unmodified Apple Game Porting Toolkit 4.0 beta 4 components as a separate resource, not MIT software. Under the included Apple agreement EA18380 §§2A(i), 2A(iii), 2C and 2D, use is limited to developing, testing or evaluating video games on Apple-branded products. This is not a general gameplay licence. The framework must remain whole; the files may not be modified. Keep Apple's notices. Omit the package for commercial redistribution. See `Licour.app/Contents/Resources/D3DMetal/{License,Acknowledgements}.rtf` and the framework's own licence.

On macOS 27 or newer, Steam setup offers the licence with Licour Wine x86_64. Choose **Use DXMT** to skip or **Agree and Enable D3DMetal** to install locally for evaluation. Alternatively use Engines → Enable D3DMetal. The imported layer is shared, not copied into each prefix. It is never automatically replaced. A new x86_64 Steam bottle keeps D3DMetal only after a DirectX 12 FL12_0 device check. Failure falls back to DXMT (not DirectX 12). Older systems can import a compatible toolkit manually. MetalSharp arm64 bottles continue to use DXMT.

## Provenance and packaging

Apple files only, obtained from the [MetalSharp-Wine 16.0 x86_64 distribution](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v16.0) (`MetalSharp-Wine-16.0-x86_64.zip`, SHA-256 `9f7ab576b7c0deaaedf8cb7e9ebcd0301836b38683ec9fd7eed6255f30778e63`; [provenance](https://github.com/metalsharp/MetalSharp-Wine/blob/v16.0/docs/PROVENANCE.md)). No MetalSharp launcher, engine, patches or cache library are included. From `Contents/share/metalsharp/runtime/d3dmetal-gptk4-beta4/` stage only:

- `License.rtf`, `Acknowledgements.rtf`;
- `external/D3DMetal.framework` in its entirety and `external/libd3dshared.dylib`;
- `wine/x86_64-windows` and `wine/x86_64-unix`, preserving relative links. Do not include AppleDouble metadata or CrossArchitecture.framework.

Set `LICOUR_D3DMETAL_DIR` to this staging directory when running `scripts/make-dmg.sh`. Leave unset to build without any bundled Apple layer. `scripts/check-d3dmetal.py` pins the exact files and link targets including PE modules, and verifies the Apple signatures on the framework and native libraries before and after signing the outer app. A digest verifies the pinned copy; it is not an independent Apple signature on Windows DLLs. Re-check provenance, licence, signatures and hardware tests before changing the pin.
