# Module: ipc

**Status:** implemented. See the [validation index](../../validation/index.md) for platform coverage.

## Goals

- Define the protobuf message envelope and length-prefixed frame codec.
- Provide daemon-side accept/serve and adapter-side dial/client helpers.
- Negotiate protocol version at Connect; enforce max frame size.

## Boundaries

- **In scope:** transport glue (UDS / Named Pipe), framing, encode/decode, connection lifecycle hooks.
- **Out of scope:** compose/convert logic (engine), session policy beyond connection multiplexing, host IME APIs.

## Source locations

| Path | Role |
| --- | --- |
| `cmd/tsimed` | Opens IPC listener via this module |
| `internal/ipc` | Server, client, frame codec |
| `proto/ime/v1/ime.proto` | Message definitions |
| `platforms/common/CMakeLists.txt` | Generates C++ bindings in the build directory and builds the native IPC library |
| `platforms/common/native` | Native client, framing and C API |

## Related

- [ADR 0001](../../decisions/0001-ipc-protobuf-framed.md)
- [processModel.md](../../architecture/processModel.md)
