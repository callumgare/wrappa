# ``WrappaWine``

The core module `wine`.

## Overview

A Wrappfile that runs Windows programs writes `USE wine`, then builds on one
of its Wine versions and uses its instructions (`WINE::INSTALL`,
`WINE::PREFIX`, …). A caller that builds such Wrappfiles links this product
and gives ``Wine`` in its configuration's `coreModules`; it brings
`rosetta`, which it uses.
