#!/usr/bin/env python3
"""Check the unmodified GPTK 4 beta 4 evaluation payload before AND after signing."""
import hashlib
from pathlib import Path
import subprocess
import sys

# See docs/d3dmetal.md for provenance; covers every relative filename, link target and file.
EXPECTED = "7c35865a95145290820b0d16e6495fac3d25e170022f7a2f43522d96e0f61c97"
root = Path(sys.argv[1])
if root.is_symlink() or not root.is_dir():
    sys.exit("Expected a D3DMetal redistributables directory")
manifest = hashlib.sha256()
for item in sorted(root.rglob("*")):
    if item.is_symlink():
        target = item.readlink()
        if target.is_absolute() or root.resolve() not in item.resolve(strict=True).parents:
            sys.exit(f"Invalid link: {item}")
        value = str(target)
    elif item.is_dir():
        continue
    elif item.is_file():
        value = hashlib.sha256(item.read_bytes()).hexdigest()
    else:
        sys.exit(f"Unexpected file: {item}")
    manifest.update(f"{item.relative_to(root)}={value}\n".encode())
if manifest.hexdigest() != EXPECTED:
    sys.exit("Unexpected GPTK files, signatures, links or notices; refusing to bundle")
framework = root / "external/D3DMetal.framework"
for binary in [framework, root / "external/libd3dshared.dylib", *(framework / "Resources").glob("*.dylib")]:
    subprocess.run(["codesign", "--verify", "--strict", "--all-architectures", "-R=anchor apple", binary], check=True)
print("D3DMetal 4.0b4: payload, notices and Apple signatures verified")
