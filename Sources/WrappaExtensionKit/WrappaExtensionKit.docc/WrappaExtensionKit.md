# ``WrappaExtensionKit``

Write a handler: the code behind a custom instruction or another extension
point.

## Overview

A `.wap` file extends wrappa with `REGISTER`: an instruction of its own, an
unpacker, a path scheme, an editor, a command runner, a mount type, a tool or
a watchable. A handler written as a program in Swift links this kit, and
only it: the kit depends on Foundation alone.

Each extension point is a protocol (``WrappaInstruction``, ``WrappaUnpacker``,
``WrappaPathScheme``, ``WrappaEditor``, ``WrappaCommandRunner``,
``WrappaMountType``, ``WrappaTool``, ``WrappaWatchable``), whose type declares
its ``Signature`` and does its work given a ``StepContext``. A program serves
its types with ``WrappaHandlerProgram``, which answers wrappa's messages on
its own descriptor; a caller of `Wrappa` can answer the same types
in-process instead.

Values cross the protocol as ``JSONValue``, checked against a ``Schema``.
