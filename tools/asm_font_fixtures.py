"""Locate exact font fixtures across distributions; missing fixtures are errors.

Only tests import this module. The standalone assembly renderer has its own
bounded font discovery and does not invoke Python or fontconfig.
"""
from functools import lru_cache
import os
from pathlib import Path

@lru_cache(maxsize=None)
def resolve_font(requested):
    """Return a filename string for the same font basename, never a substitute.

    ZTTY_TEST_FONT_DIR may contain os.pathsep-separated fixture roots. Existing
    requested paths take precedence, then explicit roots, then system data.
    """
    path=Path(requested)
    if path.is_file():return str(path)
    roots=[Path(p) for p in os.environ.get('ZTTY_TEST_FONT_DIR','').split(os.pathsep) if p]
    roots += [Path('/usr/share/fonts'),Path('/usr/local/share/fonts')]
    name=path.name
    for root in roots:
        direct=root/name
        if direct.is_file():return str(direct)
        if root.is_dir():
            matches=sorted(p for p in root.rglob(name) if p.is_file())
            if matches:return str(matches[0])
    raise FileNotFoundError(f'Required font fixture {name!r} is absent; install its font package or set ZTTY_TEST_FONT_DIR (searched: {roots})')
