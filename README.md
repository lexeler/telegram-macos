Runs the storage and the browser state of mini apps from before and after the change on the same random steps, for the pull request that adds `WebAppState` to `packages/WebAppUI`.

It needs Linux, Swift 6.2.3, `packages/Loom`, the engine of `python3 -B tools/portable-client/stage.py --engine <engine>` and its built Rust library. Use a throwaway checkout: `prepare.py` adds four targets to `packages/WebAppUI`.

    python3 prepare.py --repo <checkout of the pull request> --old 13b6eb03
    cd <checkout>
    export TELEGRAM_ENGINE=<engine> LOOM_PORTABLE=1
    swift run --package-path packages/WebAppUI Compare

The old code is cut out of the given commit unchanged. `src/OldSide.swift` holds its stand-ins for the account, `Platform.current.secrets` and hidden chats. `Compare 0.1` runs a tenth of the steps.
