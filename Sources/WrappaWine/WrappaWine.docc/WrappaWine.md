# ``WrappaWine``

The core module `wine`.

## Overview

A `.wap` file that runs Windows programs writes `USE wine`, then builds on one
of its Wine versions and uses its instructions (`WINE::INSTALL`,
`WINE::PREFIX`, …). A caller that builds such `.wap` files links this product
and gives ``Wine`` in its configuration's `coreModules`; it brings
`rosetta`, which it uses.
