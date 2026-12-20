{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.openergo;
  tomlFormat = pkgs.formats.toml { };
  inherit (lib)
    mkEnableOption
    mkOption
    mkIf
    types
    ;

  generated = import ./config.generated.nix { inherit lib; };
  dwellClickAllowed = (cfg.settings.dwell_click.allow or null) == true;

  # All optional fields, including lists and maps, default to null. Keep
  # explicitly configured empty tables and map entries, even after cleanup.
  cleanToml =
    value:
    if builtins.isAttrs value then
      lib.mapAttrs (_: cleanToml) (lib.filterAttrs (_: v: v != null) value)
    else if builtins.isList value then
      map cleanToml value
    else
      value;

  configToml = tomlFormat.generate "openergo.toml" (cleanToml cfg.settings);
  clientConfigToml = tomlFormat.generate "openergo-client.toml" (cleanToml cfg.client.settings);
in
{
  options.services.openergo = {
    enable = mkEnableOption "Openergo input device monitoring service";

    package = mkOption {
      type = types.package;
      description = "The openergo-server package to use.";
    };

    logLevel = mkOption {
      type = types.str;
      default = "info";
      description = "Value of the `RUST_LOG` environment variable for the server service.";
    };

    settings = mkOption {
      type = types.submodule {
        options = generated.serverOptions;
        # The server requires a usage section even without per-device settings.
        config.usage.default_pointer_hand = lib.mkDefault "right";
      };
      default = { };
      description = "Server settings using the TOML field names.";
    };

    cli = {
      package = mkOption {
        type = types.package;
        description = "The openergo-cli package to install system-wide (provides the `openergo` binary).";
      };
    };

    client = {
      enable = mkEnableOption "Openergo client user service";

      package = mkOption {
        type = types.package;
        description = "The openergo-client package to use.";
      };

      logLevel = mkOption {
        type = types.str;
        default = "info";
        description = "Value of the `RUST_LOG` environment variable for the client service.";
      };

      settings = mkOption {
        type = types.submodule { options = generated.clientOptions; };
        default = { };
        description = "Client settings using the TOML field names.";
      };

      users = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          Users for whom the openergo-client user service will be enabled.
          The service starts automatically at login for each listed user.
        '';
      };
    };

    socket = {
      user = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          User (name or UID) to own the socket at `/run/openergo.sock`.
        '';
      };
      group = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Group (name or GID) to own the socket at `/run/openergo.sock`. If set
          with `user`, overrides the user's primary group.
        '';
      };
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ cfg.cli.package ];

    assertions = [
      {
        assertion = !dwellClickAllowed || config.hardware.uinput.enable;
        message = ''
          services.openergo.settings.dwell_click.allow requires hardware.uinput.enable = true;
          the uinput kernel module and group are needed for virtual device support
        '';
      }
    ];

    systemd.user.services.openergo-client = mkIf cfg.client.enable {
      description = "Openergo client";
      wantedBy = [ "default.target" ];
      after = [ "graphical-session.target" ];

      unitConfig = lib.optionalAttrs (cfg.client.users != [ ]) {
        ConditionUser = map (user: "|${user}") cfg.client.users;
      };

      environment.RUST_LOG = cfg.client.logLevel;

      serviceConfig = {
        ExecStart = "${cfg.client.package}/bin/openergo-client --config ${clientConfigToml}";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    systemd.sockets.openergo = {
      description = "Openergo IPC socket";
      wantedBy = [ "sockets.target" ];

      socketConfig = {
        ListenStream = "/run/openergo.sock";
        SocketMode = "0660";
        RemoveOnStop = true;
      }
      // lib.optionalAttrs (cfg.socket.user != null) {
        SocketUser = cfg.socket.user;
      }
      // lib.optionalAttrs (cfg.socket.group != null) {
        SocketGroup = cfg.socket.group;
      };
    };

    systemd.services.openergo = {
      description = "Openergo input device monitoring service";
      wantedBy = [ "multi-user.target" ];
      requires = [ "openergo.socket" ];
      after = [
        "openergo.socket"
        "systemd-udevd.service"
      ];

      serviceConfig = {
        DynamicUser = true;
        SupplementaryGroups = [
          "input"
        ]
        ++ lib.optionals dwellClickAllowed [ "uinput" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        PrivateTmp = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_NETLINK"
        ];
        IPAddressDeny = "any";
        ExecStart = "${cfg.package}/bin/openergo-server --config ${configToml}";
        Restart = "on-failure";
        RestartSec = 5;
      };

      environment.RUST_LOG = cfg.logLevel;
    };
  };
}
