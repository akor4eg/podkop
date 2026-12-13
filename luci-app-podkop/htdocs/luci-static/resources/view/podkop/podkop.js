"use strict";
"require view";
"require form";
"require baseclass";
"require network";
"require uci";
"require view.podkop.main as main";

// Settings content
"require view.podkop.settings as settings";

// Sections content
"require view.podkop.section as section";

// Dashboard content
"require view.podkop.dashboard as dashboard";

// Diagnostic content
"require view.podkop.diagnostic as diagnostic";

const EntryPoint = {
  async render() {
    main.injectGlobalStyles();

    // Options of features the installed sing-box does not have are not created
    const singBoxFeatures = await main.CustomPodkopMethods.getSingBoxFeatures();

    const podkopMap = new form.Map(
      "podkop",
      _("Podkop Settings"),
      _("Configuration for Podkop service"),
    );
    // Enable tab views
    podkopMap.tabbed = true;

    // Sections tab
    const sectionsSection = podkopMap.section(
      form.TypedSection,
      "section",
      _("Sections"),
    );
    sectionsSection.anonymous = false;
    sectionsSection.addremove = true;
    sectionsSection.template = "cbi/simpleform";

    // Hide the predefined 'whitelist' section visually in default mode without
    // filtering cfgsections(), so LuCI never drops it from the UCI config.
    const whitelistStyle = document.createElement("style");
    whitelistStyle.textContent = `
      .podkop-hide-whitelist #cbi-podkop-section > .cbi-section-remove:has(button[data-section-id="whitelist"]),
      .podkop-hide-whitelist #cbi-podkop-section > .cbi-section-remove:has(button[data-section-id="whitelist"]) + h3,
      .podkop-hide-whitelist #cbi-podkop-whitelist {
        display: none !important;
      }
    `;
    document.head.appendChild(whitelistStyle);

    // Render section content
    section.createSectionContent(sectionsSection, singBoxFeatures);

    // Settings tab
    const settingsSection = podkopMap.section(
      form.TypedSection,
      "settings",
      _("Settings"),
    );
    settingsSection.anonymous = true;
    settingsSection.addremove = false;
    // Make it named [ config settings 'settings' ]
    settingsSection.cfgsections = function () {
      return ["settings"];
    };

    // Render settings content
    settings.createSettingsContent(settingsSection, singBoxFeatures);

    // Diagnostic tab
    const diagnosticSection = podkopMap.section(
      form.TypedSection,
      "diagnostic",
      _("Diagnostics"),
    );
    diagnosticSection.anonymous = true;
    diagnosticSection.addremove = false;
    diagnosticSection.cfgsections = function () {
      return ["diagnostic"];
    };

    // Render diagnostic content
    diagnostic.createDiagnosticContent(diagnosticSection);

    // Dashboard tab
    const dashboardSection = podkopMap.section(
      form.TypedSection,
      "dashboard",
      _("Dashboard"),
    );
    dashboardSection.anonymous = true;
    dashboardSection.addremove = false;
    dashboardSection.cfgsections = function () {
      return ["dashboard"];
    };

    // Render dashboard content
    dashboard.createDashboardContent(dashboardSection);

    // Inject core service
    main.coreService();

    const mapNode = await podkopMap.render();
    const syncWhitelistVisibility = () => {
      const mode =
        uci.get("podkop", "settings", "routing_mode") || "default";
      mapNode.classList.toggle("podkop-hide-whitelist", mode !== "whitelist");
    };
    syncWhitelistVisibility();
    mapNode.addEventListener("widget-change", syncWhitelistVisibility);

    return mapNode;
  },
};

return view.extend(EntryPoint);
