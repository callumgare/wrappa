// Written by Scripts/rebuild-core-modules from Modules/wine. Don't edit.
import Wrappa
import WrappaRosetta
import WrappaWineHandlers

/// The core module wine (docs/modules/wine.md).
public enum Wine: CoreModule {
  /// The module, as wrappa reads it: its .wap file, its handlers and the modules it uses.
  public static let source = CoreModuleSource(
    name: "wine", fileText: fileText, revision: "199a0cb09ccef84e",
    handlers: WineHandlers.handlers,
    uses: [Rosetta.self])

  static let fileText = #"""
    # wine: Windows programs, through Wine under Rosetta (docs/modules/wine.md). Its handlers
    # are Sources/WrappaWineHandlers, its library Sources/WineKit, and its table of versions
    # Modules/wine/data/versions.json, which its stages below follow.
    USE rosetta

    # docs/modules/wine/prefix.md § "The Windows user"
    CONST user = "wrappa"
    # The prefix's folder in the tree, the registry editor's default target
    # (docs/modules/wine/registry.md § "Editing the registry").
    CONST prefix = "SharedSupport/wine-prefix"

    # The module's own states, set only by its handlers (docs/modules/wine.md).
    # none, created or packed (§ "The prefix").
    STATE prefix = "none"
    # Where the prefix was packed, which a later path into C: names.
    STATE packed-at = ""
    # The version WINE::INSTALL laid in, and its features (§ "Versions and their features").
    STATE version = ""
    STATE has --kind=list --of=text = []
    # Each letter WINE::DRIVE gave, to its folder in the app (§ "Drives").
    STATE drives --kind=object = {}
    # Each drive at a path of the Mac's, by its letter, as the prefix's record lists it.
    STATE mac-drives --kind=object = {}
    # Each change a build's EDIT --registry made to the prefix, and where, which a launch's
    # wine::registry mount that owns it warns of (§ "Registry layers").
    STATE registry-edits --kind=list --of=object = []

    # docs/modules/wine.md § "Its stores"
    STORE prefix-data --key=cafe.cals.wrappa.wine.prefix-data --retention=keep --exclusive
    STORE temp --key=cafe.cals.wrappa.wine.temp --retention=cache
    STORE gstreamer --key=cafe.cals.wrappa.wine.gstreamer --retention=cache
    STORE gstreamer-build --key=cafe.cals.wrappa.wine.gstreamer-build --retention=cache --shared-by=key

    REGISTER INSTRUCTION install ./Handlers/
    REGISTER INSTRUCTION prefix-form ./Handlers/
    REGISTER INSTRUCTION prefix-create ./Handlers/
    REGISTER INSTRUCTION prefix-pack ./Handlers/
    REGISTER INSTRUCTION prefix-unpack ./Handlers/
    REGISTER INSTRUCTION prefix-delete ./Handlers/
    REGISTER COMMAND-RUNNER ./Handlers/
    REGISTER PATH-SCHEME wine --short=^[A-Za-z]:[\\/] ./Handlers/
    REGISTER INSTRUCTION drive ./Handlers/
    REGISTER INSTRUCTION winetricks ./Handlers/
    REGISTER INSTRUCTION dxmt ./Handlers/
    REGISTER INSTRUCTION dxvk ./Handlers/
    REGISTER EDITOR --option=registry --option=registry-remove --option=registry-import --default-target=${const.prefix} ./Handlers/
    REGISTER MOUNT-TYPE drive ./Handlers/
    REGISTER MOUNT-TYPE link ./Handlers/
    REGISTER MOUNT-TYPE registry ./Handlers/
    REGISTER WATCHABLE CPU-IDLE ./Handlers/
    # docs/modules/wine/prefix.md § "Tools"
    REGISTER TOOL shadows ./Handlers/
    REGISTER TOOL audit ./Handlers/

    # docs/modules/wine/running-programs.md § "Direct3D 10 and 11": Wine's own Direct3D first, prefix-wide.
    REGISTER INSTRUCTION builtin-direct3d
      EDIT --registry="HKCU\Software\Wine\DllOverrides\d3d8=builtin,native"
      EDIT --registry="HKCU\Software\Wine\DllOverrides\d3d9=builtin,native"
      EDIT --registry="HKCU\Software\Wine\DllOverrides\d3d10core=builtin,native"
      EDIT --registry="HKCU\Software\Wine\DllOverrides\d3d11=builtin,native"
      EDIT --registry="HKCU\Software\Wine\DllOverrides\dxgi=builtin,native"
    END

    # docs/modules/wine/running-programs.md § "Signals": a signal on CPU-IDLE, given its process when armed.
    REGISTER INSTRUCTION busy-signal
      PARAM idle-after --option --kind=duration --default=10s
      RETURN SIGNAL
        PARAM process --kind=process
        ON CPU-IDLE ${param.idle-after}
      END
    END

    # docs/internals/wine.md § "Making a prefix": a block, as a code instruction can't register an
    # ON BUILD END; exactly one form, which PREFIX-FORM checks.
    REGISTER INSTRUCTION prefix
      PARAM create --option --kind=bool
      PARAM pack --option --kind=bool
      PARAM unpack --option --kind=bool
      PARAM delete --option --kind=bool
      PREFIX-FORM --create=${param.create} --pack=${param.pack} --unpack=${param.unpack} --delete=${param.delete}
      IF param.create
        PREFIX-CREATE
        ON BUILD END
          IF state.prefix == "created"
            PREFIX-PACK --at-build-end
          END
        END
      ELSE IF param.pack
        PREFIX-PACK
      ELSE IF param.unpack
        # "sets prefix to created, so the end packs it again": a build FROM an older app
        # runs none of that app's ON BUILD ENDs.
        PREFIX-UNPACK
        ON BUILD END
          IF state.prefix == "created"
            PREFIX-PACK --at-build-end
          END
        END
      ELSE IF param.delete
        PREFIX-DELETE
      END
    END

    # A stage for each version, named by its build id, as Modules/wine/data/versions.json
    # lists them.
    # docs/modules/wine.md § "Wine in the app"
    STAGE macfixes-11.23-build7
      INSTALL --version=macfixes-11.23-build7
    END

    STAGE macfixes-11.23-build6
      INSTALL --version=macfixes-11.23-build6
    END

    STAGE macfixes-11.23-build5
      INSTALL --version=macfixes-11.23-build5
    END

    STAGE macfixes-11.23-build4
      INSTALL --version=macfixes-11.23-build4
    END

    STAGE macfixes-11.23-build3
      INSTALL --version=macfixes-11.23-build3
    END

    STAGE macfixes-11.23-build1
      INSTALL --version=macfixes-11.23-build1
    END

    STAGE macfixes-11.22-build1
      INSTALL --version=macfixes-11.22-build1
    END
    """#
}
