"""Extract a specific .tflite section from a .litertlm bundle to a standalone file.

Usage:
    python extract_tflite.py <bundle.litertlm> <section_idx> <output.tflite>
"""

import sys
from pathlib import Path

from ai_edge_litert.internal import (
    litertlm_core,
    litertlm_header_schema_py_generated as schema,
)


def extract(bundle_path: str, section_idx: int, output_path: str) -> None:
    data = Path(bundle_path).read_bytes()
    assert data[:8] == b"LITERTLM"
    header_end = int.from_bytes(data[24:32], "little")
    header_buf = data[litertlm_core.HEADER_BEGIN_BYTE_OFFSET:header_end]
    meta = schema.LiteRTLMMetaData.GetRootAs(header_buf, 0)
    sec = meta.SectionMetadata()

    obj = sec.Objects(section_idx)
    begin = obj.BeginOffset()
    end = obj.EndOffset()
    dtype_name = litertlm_core.any_section_data_type_to_string(obj.DataType())
    print(f"Extracting section {section_idx}: {dtype_name}, bytes {begin}..{end} ({(end-begin)/1e6:.1f} MB)")

    Path(output_path).write_bytes(data[begin:end])
    print(f"Wrote {output_path}")


if __name__ == "__main__":
    extract(sys.argv[1], int(sys.argv[2]), sys.argv[3])
