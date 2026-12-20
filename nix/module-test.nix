{
  pkgs,
  nixosSystem,
  module,
}:
let
  inherit (pkgs) lib;
  system = nixosSystem {
    modules = [
      module
      {
        nixpkgs.pkgs = pkgs;
        system.stateVersion = "26.11";
        services.openergo = {
          enable = true;
          client.enable = true;
          # Keep the binaries out of the TOML files' string contexts.
          package = pkgs.emptyDirectory;
          client.package = pkgs.emptyDirectory;
        };
      }
    ];
  };
  evaluate = extra: (system.extendModules { modules = [ extra ]; }).config;
  minimal = system.config;
  server = {
    dwell_click.allow = true;
    devices = {
      auto_detect = false;
      include."keyboard.1" = {
        vendor_id = "1234";
        model_id = "5678";
      };
      exclude."spare board".name = "Spare";
    };
    usage = {
      default_pointer_hand = "left";
      exclude = [ "spare board" ];
      devices."keyboard.1" = {
        key_profile = "ansi_qwerty";
        key_overrides.KEY_SPACE = "right";
      };
      devices."spare board" = { };
    };
  };
  client = {
    dwell_click.sound = true;
    telemetry.report_usage = false;
    devices."pad.1" = {
      type = "midi";
      port = "pad";
      controls."pain knob" = {
        message = "cc";
        channel = 0;
        number = 0;
        direction = "in_out";
      };
    };
    pain.sources."left wrist" = {
      source = "pain knob";
      bias = "left";
    };
    credit = {
      limits.break = 2000;
      costs.left.modifier.ctrl_per_sec = 0;
      rate_boost.key.baseline_per_sec = 4.5;
      notifications = { };
    };
  };
  configured = evaluate {
    hardware.uinput.enable = true;
    services.openergo = {
      socket = {
        user = "alex";
        group = "input";
      };
      settings = server;
      client.settings = client;
      client.users = [ "alex" ];
    };
  };
  withoutUinput = evaluate { services.openergo.settings.dwell_click.allow = true; };
  rejected =
    settings:
    let
      cfg = (evaluate { services.openergo = settings; }).services.openergo;
    in
    !(builtins.tryEval (builtins.deepSeq [ cfg.settings cfg.client.settings ] true)).success;

  groups = cfg: cfg.systemd.services.openergo.serviceConfig.SupplementaryGroups;
  socket = configured.systemd.sockets.openergo.socketConfig;
  configFile = service: lib.last (lib.splitString " --config " service.serviceConfig.ExecStart);
  # The Rust test loads the actual files passed to each service and compares
  # them to the original settings, including all defaults and empty tables.
  files = cfg: expected: {
    inherit expected;
    server = configFile cfg.systemd.services.openergo;
    client = configFile cfg.systemd.user.services.openergo-client;
  };
in
assert socket.SocketUser == "alex" && socket.SocketGroup == "input";
assert configured.systemd.user.services.openergo-client.unitConfig.ConditionUser == [ "|alex" ];
assert groups minimal == [ "input" ];
assert
  groups configured == [
    "input"
    "uinput"
  ];
assert lib.any (
  a: !a.assertion && lib.hasPrefix "services.openergo.settings.dwell_click.allow" a.message
) withoutUinput.assertions;
assert rejected { settings.socket.path = "/tmp/socket"; };
assert rejected { settings.devices.include.keyboard.unknown = true; };
assert rejected { client.settings.dwell_click.unknown = true; };
assert rejected { settings.usage.default_pointer_hand = "middle"; };
assert rejected { client.settings.devices.keyboard.type = "unknown"; };
assert rejected { client.settings.devices.keyboard.port = "keyboard"; };
assert rejected { client.settings.credit.rate_boost.key.enabled = true; };
assert rejected {
  client.settings.devices.pad = {
    type = "midi";
    controls.knob = {
      message = "cc";
      channel = 256;
      number = 1;
    };
  };
};
[
  (files minimal {
    server.usage.default_pointer_hand = "right";
    client = { };
  })
  (files configured { inherit server client; })
]
