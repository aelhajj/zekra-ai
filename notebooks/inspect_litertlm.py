"""Parse a .litertlm bundle and dump all section metadata + decoded LLM metadata.

Use this to inspect the official `gemma-4-E2B-it.litertlm` and see exactly what
LLM_METADATA values the engine expects. Run locally — uses the ai_edge_litert
Python package installed in .venv.
"""

import sys
from pathlib import Path

from ai_edge_litert.internal import (
    litertlm_core,
    litertlm_header_schema_py_generated as schema,
    llm_metadata_pb2,
)


def _decode_kv_value(kv) -> str:
    """Decode a KeyValuePair's union Value using its ValueType tag."""
    value_table = kv.Value()
    if value_table is None:
        return "(none)"
    obj = schema.VdataCreator(kv.ValueType(), value_table)
    if obj is None:
        return "(unknown)"
    v = getattr(obj, "value", None)
    if isinstance(v, bytes):
        return v.decode(errors="replace")
    return repr(v)


def inspect(path: str, save_metadata_to: str | None = None) -> None:
    data = Path(path).read_bytes()

    magic = data[:8]
    assert magic == b"LITERTLM", f"Bad magic: {magic!r}"

    major = int.from_bytes(data[8:12], "little")
    minor = int.from_bytes(data[12:16], "little")
    patch = int.from_bytes(data[16:20], "little")
    header_end = int.from_bytes(data[24:32], "little")

    print(f"File: {path} ({len(data) / 1e9:.2f} GB)")
    print(f"Format version: {major}.{minor}.{patch}")
    print(f"Header: bytes 32..{header_end}")
    print()

    header_buf = data[litertlm_core.HEADER_BEGIN_BYTE_OFFSET:header_end]
    meta = schema.LiteRTLMMetaData.GetRootAs(header_buf, 0)

    sys_meta = meta.SystemMetadata()
    if sys_meta is not None:
        print("=== System metadata ===")
        for i in range(sys_meta.EntriesLength()):
            kv = sys_meta.Entries(i)
            key = kv.Key().decode() if kv.Key() else "?"
            print(f"  {key}")
        print()

    sec_meta = meta.SectionMetadata()
    print(f"=== Sections ({sec_meta.ObjectsLength()}) ===")

    llm_meta_section = None
    for i in range(sec_meta.ObjectsLength()):
        obj = sec_meta.Objects(i)
        dtype = obj.DataType()
        begin = obj.BeginOffset()
        end = obj.EndOffset()
        dtype_name = litertlm_core.any_section_data_type_to_string(dtype)
        size_mb = (end - begin) / 1e6
        print(f"  [{i}] {dtype_name}: bytes {begin}..{end} ({size_mb:.1f} MB)")

        for j in range(obj.ItemsLength()):
            kv = obj.Items(j)
            key = kv.Key().decode() if kv.Key() else "?"
            value = _decode_kv_value(kv)
            print(f"       {key}: {value}")

        if dtype == schema.AnySectionDataType.LlmMetadataProto:
            llm_meta_section = (begin, end)

    print()
    if llm_meta_section is None:
        print("No LlmMetadataProto section found.")
        return

    begin, end = llm_meta_section
    proto_bytes = data[begin:end]
    meta_proto = llm_metadata_pb2.LlmMetadata()
    meta_proto.ParseFromString(proto_bytes)

    print("=== LLM Metadata (decoded protobuf) ===")
    print(meta_proto)

    if save_metadata_to:
        Path(save_metadata_to).write_bytes(proto_bytes)
        print(f"\nRaw LLM_METADATA bytes saved to: {save_metadata_to} ({len(proto_bytes)} bytes)")


if __name__ == "__main__":
    path = sys.argv[1] if len(sys.argv) > 1 else "models/gemma4-e2b-base/gemma-4-E2B-it.litertlm"
    save_to = sys.argv[2] if len(sys.argv) > 2 else None
    inspect(path, save_metadata_to=save_to)
