#!/usr/bin/env python3
"""Owner-approved wider zoom-out range; all Vela zoom paths retain their native formula."""
from pathlib import Path
import subprocess
import sys
root = Path(sys.argv[1]).resolve()
if subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip() != '7486fe6bc1c99915ac10620d491eab029b211fbc':
    raise SystemExit('Unexpected Vela revision')
p = root / 'src/renderers/native/core/ViewportState.ts'
s = p.read_text()
old = 'export const MIN_BAR_SPACING = 0.5;'
if s.count(old) != 1:
    raise SystemExit('Unexpected Vela zoom-out floor')
p.write_text(s.replace(old, '// [User authorized 2026-12-31] Allow a broader view of the existing 1500-bar series.\nexport const MIN_BAR_SPACING = 0.2;', 1))
