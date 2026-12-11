# ``WrappaRosetta``

The core module `rosetta`.

## Overview

A Wrappfile that runs x86_64 code on Apple silicon writes `USE rosetta` and
`ROSETTA::REQUIRE`. A caller that builds such Wrappfiles links this product
and gives ``Rosetta`` in its configuration's `coreModules`.
