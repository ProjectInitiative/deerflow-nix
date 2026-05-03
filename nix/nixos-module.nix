{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.deerflow;
in
{
  options.services.deerflow = {
    enable = lib.mkEnableOption "DeerFlow services";

    backend = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable DeerFlow backend (gateway).";
      };
      package = lib.mkOption {
        type = lib.types.package;
        description = "The DeerFlow backend package to use.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 8001;
        description = "Port for the backend gateway.";
      };
      configPath = lib.mkOption {
        type = lib.types.path;
        description = "Path to the config.yaml file.";
      };
      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Environment file containing secrets (API keys, etc).";
      };
    };

    frontend = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable DeerFlow frontend.";
      };
      package = lib.mkOption {
        type = lib.types.package;
        description = "The DeerFlow frontend package to use.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3000;
        description = "Port for the frontend.";
      };
      backendUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://localhost:8001";
        description = "URL of the backend gateway.";
      };
      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Environment file containing secrets (BETTER_AUTH_SECRET, etc).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.deerflow-backend = lib.mkIf cfg.backend.enable {
      description = "DeerFlow Backend Gateway";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = "${cfg.backend.package}/bin/deer-flow-gateway --host 0.0.0.0 --port ${toString cfg.backend.port}";
        Environment = [
          "DEER_FLOW_CONFIG_PATH=${cfg.backend.configPath}"
        ];
        EnvironmentFile = lib.mkOptional (cfg.backend.environmentFile != null) cfg.backend.environmentFile;
        Restart = "always";
        User = "deerflow";
        Group = "deerflow";
        StateDirectory = "deerflow";
        WorkingDirectory = "/var/lib/deerflow";
      };
    };

    systemd.services.deerflow-frontend = lib.mkIf cfg.frontend.enable {
      description = "DeerFlow Frontend";
      after = [
        "network.target"
        "deerflow-backend.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = "${cfg.frontend.package}/bin/deerflow-frontend";
        Environment = [
          "PORT=${toString cfg.frontend.port}"
          "NEXT_PUBLIC_GATEWAY_URL=${cfg.frontend.backendUrl}"
        ];
        EnvironmentFile = lib.mkOptional (
          cfg.frontend.environmentFile != null
        ) cfg.frontend.environmentFile;
        Restart = "always";
        User = "deerflow";
        Group = "deerflow";
      };
    };

    users.users.deerflow = {
      isSystemUser = true;
      group = "deerflow";
      description = "DeerFlow service user";
    };
    users.groups.deerflow = { };
  };
}
