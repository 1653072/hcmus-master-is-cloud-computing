"""Build a small data ISO from a folder (Ubuntu 'cidata' seed, Windows autounattend).

Usage: python make_iso.py <source-folder> <output.iso> <volume-label>
Needs: pip install pycdlib
"""
import io
import os
import sys

import pycdlib


def main():
    src, out, label = sys.argv[1], sys.argv[2], sys.argv[3]
    iso = pycdlib.PyCdlib()
    iso.new(interchange_level=4, joliet=3, rock_ridge="1.09", vol_ident=label)
    for i, name in enumerate(sorted(os.listdir(src))):
        path = os.path.join(src, name)
        if not os.path.isfile(path):
            continue
        # Real ISO9660 name too: Windows Setup (WinPE) ignores Joliet/Rock Ridge
        # names when it looks for autounattend.xml. Level 4 allows these names.
        iso_name = "/" + name.upper().replace("-", "_") + ";1"
        with open(path, "rb") as f:
            data = f.read()
        iso.add_fp(io.BytesIO(data), len(data), iso_name, rr_name=name, joliet_path="/" + name)
    iso.write(out)
    iso.close()
    print(f"{out} ({label})")


if __name__ == "__main__":
    main()
