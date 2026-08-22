import Toybox.Lang;

//! Build-time configuration.
//!
//! Sideloaded Connect IQ apps do not reliably expose their settings in Garmin
//! Connect Mobile — that mechanism assumes a store install. Until this app is
//! published, the proxy details are compiled in instead.
//!
//! App settings still take precedence when they exist, so nothing here has to
//! change once the app is installed from the store.
//!
//! ==========================================================================
//!  DO NOT COMMIT REAL VALUES.
//!
//!  This file is tracked with empty defaults, then marked skip-worktree so
//!  local edits stay local:
//!
//!      git update-index --skip-worktree edge-ride-app/source/Config.mc
//!
//!  To undo:
//!      git update-index --no-skip-worktree edge-ride-app/source/Config.mc
//! ==========================================================================
module Config {
    //! e.g. "https://clean-view-route-proxy.example.workers.dev" -- no trailing slash.
    const PROXY_URL = "";

    //! The shared secret set as the Worker's PROXY_TOKEN.
    const PROXY_TOKEN = "";
}
