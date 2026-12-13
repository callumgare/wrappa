# ``WrappaRuntime``

Stores and their locks, as a build and a running app share them.

## Overview

A store is a folder an app keeps outside its bundle (the person's saves, a
Wine prefix), declared in the `.wap` file with `STORE`. Where each lives, who
shares it, and how its lock is held must be the same whether a build, the
launcher wrappa lays into every app, or a caller's own launcher reads it, so
it's here, in a library of its own.

A caller whose apps have a launcher of their own (`APP --executable`) finds
its stores' folders through ``StoreLocation`` and holds their locks with
``StoreLock``, as wrappa's launcher does.
