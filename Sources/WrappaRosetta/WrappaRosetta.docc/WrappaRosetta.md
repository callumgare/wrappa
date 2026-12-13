# ``WrappaRosetta``

The core module `rosetta`.

## Overview

A `.wap` file that runs x86_64 code on Apple silicon writes `USE rosetta` and
`ROSETTA::REQUIRE`. A caller that builds such `.wap` files links this product
and gives ``Rosetta`` in its configuration's `coreModules`.
