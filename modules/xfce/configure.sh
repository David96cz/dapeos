#!/bin/bash
# shellcheck shell=bash
# Orchestrace konfigurace XFCE.

configure_xfce() {
    log "=== STARTING CLEAN XFCE CONFIGURATION ==="
    mkdir -p "$USER_HOME/.config" "$USER_HOME/.cache" "$USER_HOME/.local"

    albert_setup
    xfce_appearance          # xfce4 konfigurace + xfce_panel_icons
    xfce_clock_locale
    xfce_theme_cleanup
    xfce_deploy_scripts      # skripty + wrappery xfce4-panel / nm-applet
    xfce_setup_apps_and_defaults
    xfce_default_apps
    flameshot_setup
    xfce_browser_launcher
    clipman16_setup
    dapeos_greeter_c_setup
    dapeos_quicksettings_c_setup
    dapeos_status_plugin_setup
    genmon_event_setup
    whiskermenu_no_run_setup
    panel_systray_gap_setup
    whisker_rename
    thunar_no_root_setup
    xfdesktop_menu_setup
    xfce_app_names
    xfce_actions_config
    templates_setup
    xfce_keyboard_shortcuts
    update_manager_setup
    welcome_setup
    dapeos_session_setup
    xfce_skel_snapshot
    xfce_fix_ownership

    log "=== XFCE CONFIGURATION COMPLETED SUCCESSFULLY ==="
}

