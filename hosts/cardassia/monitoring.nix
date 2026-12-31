# Monitoring: internet link, services, this host, logs.
#
#   smokeping_prober  one ping per second to every target (loss, latency)
#   blackbox          http/tcp/dns checks once a minute
#   node exporter     this host, including failed systemd units
#   Prometheus        stores all of the above for 400 days
#   Alloy -> Loki     journal + syslog from the LAN (syslog.nix), 90 days
#   Grafana           http://<static-ip>:3030, user "admin"
#     sops -d --extract '["grafana_admin_password"]' secrets/cardassia.yaml
#
# Only Grafana is reachable from outside this host (LAN, WireGuard, tailnet).
# Targets that say something about the network at home are in private.nix.
# Smart home data belongs in Home Assistant, not here.
{ config, lib, pkgs, private, ... }:

let
  mon = private.monitoring;

  # Pinged once per second. IPs rather than names: the prober resolves only once
  # at start and gives up if DNS is not there yet.
  pingTargets = [
    { name = "Cloudflare"; host = "1.1.1.1"; }
    { name = "Google"; host = "8.8.8.8"; }
    { name = "Quad9"; host = "9.9.9.9"; }
    { name = "Cloudflare IPv6"; host = "2606:4700:4700::1111"; }
  ] ++ mon.pingTargets;

  local = "127.0.0.1";
  ports = {
    grafana = 3030; # 3000/3001: forgejo, hedgedoc
    prometheus = 9099; # 9090: slimserver
    loki = 3100;
    alloy = 12345;
  };

  probe = { job, module, targets }: {
    job_name = job;
    metrics_path = "/probe";
    params.module = [ module ];
    scrape_interval = "60s";
    static_configs = map (t: {
      targets = [ t.target ];
      labels.ziel = t.name;
    }) targets;
    relabel_configs = [
      { source_labels = [ "__address__" ]; target_label = "__param_target"; }
      { source_labels = [ "__param_target" ]; target_label = "instance"; }
      {
        target_label = "__address__";
        replacement = "${local}:${toString config.services.prometheus.exporters.blackbox.port}";
      }
    ];
  };

  dashboards = import ./monitoring-dashboards.nix { inherit lib pkgs; };
in
{
  sops.secrets.grafana_admin_password.owner = "grafana";
  sops.secrets.grafana_secret_key.owner = "grafana";

  services.prometheus = {
    enable = true;
    listenAddress = local;
    port = ports.prometheus;
    retentionTime = "400d";
    extraFlags = [ "--storage.tsdb.retention.size=20GB" ];
    globalConfig.scrape_interval = "30s";

    exporters = {
      node = {
        enable = true;
        listenAddress = local;
        enabledCollectors = [ "systemd" ];
      };
      smokeping = {
        enable = true;
        listenAddress = local;
        hosts = map (t: t.host) pingTargets;
      };
      blackbox = {
        enable = true;
        listenAddress = local;
        configFile = pkgs.writeText "blackbox.yml" (builtins.toJSON {
          modules = {
            http = { prober = "http"; timeout = "15s"; };
            tcp = { prober = "tcp"; timeout = "10s"; };
            dns = {
              prober = "dns";
              timeout = "5s";
              dns = { query_name = "example.org"; query_type = "A"; };
            };
          };
        });
      };
    };

    scrapeConfigs = [
      {
        job_name = "node";
        static_configs = [{
          targets = [ "${local}:${toString config.services.prometheus.exporters.node.port}" ];
          labels.instance = config.networking.hostName;
        }];
      }
      {
        job_name = "ping";
        scrape_interval = "15s";
        static_configs = [{
          targets = [ "${local}:${toString config.services.prometheus.exporters.smokeping.port}" ];
        }];
        metric_relabel_configs = map (t: {
          source_labels = [ "host" ];
          regex = lib.escapeRegex t.host;
          target_label = "ziel";
          replacement = t.name;
        }) pingTargets;
      }
      (probe { job = "http"; module = "http"; targets = mon.httpTargets; })
      (probe { job = "tcp"; module = "tcp"; targets = mon.tcpTargets; })
      (probe { job = "dns"; module = "dns"; targets = mon.dnsTargets; })
    ];

    # Shown in the dashboard "Überblick"; nothing is sent anywhere yet.
    rules = [
      (builtins.toJSON {
        groups = [{
          name = "cardassia";
          rules = [
            {
              alert = "InternetWeg";
              # all public targets at once, so one provider's hiccup is no alarm
              expr = ''max(rate(smokeping_response_duration_seconds_count{ziel=~"Cloudflare|Google|Quad9"}[1m])) == 0'';
              for = "1m";
            }
            {
              alert = "Paketverlust";
              expr = ''1 - rate(smokeping_response_duration_seconds_count[10m]) / rate(smokeping_requests_total[10m]) > 0.05'';
              for = "10m";
            }
            { alert = "DienstNichtErreichbar"; expr = "probe_success == 0"; for = "5m"; }
            {
              alert = "ZertifikatLaeuftAb";
              expr = "probe_ssl_earliest_cert_expiry - time() < 14 * 86400";
              for = "1h";
            }
            { alert = "UnitFehlgeschlagen"; expr = ''node_systemd_unit_state{state="failed"} == 1''; for = "5m"; }
            {
              alert = "PlatteFastVoll";
              expr = ''node_filesystem_avail_bytes{fstype="ext4"} / node_filesystem_size_bytes < 0.07'';
              for = "30m";
            }
            {
              alert = "WenigSpeicher";
              expr = "node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes < 0.08";
              for = "15m";
            }
          ];
        }];
      })
    ];
  };

  services.loki = {
    enable = true;
    configuration = {
      auth_enabled = false;
      server = {
        http_listen_address = local;
        http_listen_port = ports.loki;
        grpc_listen_address = local;
        grpc_listen_port = 9096;
        log_level = "warn";
      };
      common = {
        instance_addr = local;
        path_prefix = config.services.loki.dataDir;
        replication_factor = 1;
        ring.kvstore.store = "inmemory";
        storage.filesystem = {
          chunks_directory = "${config.services.loki.dataDir}/chunks";
          rules_directory = "${config.services.loki.dataDir}/rules";
        };
      };
      schema_config.configs = [{
        from = "2026-12-01";
        store = "tsdb";
        object_store = "filesystem";
        schema = "v13";
        index = { prefix = "index_"; period = "24h"; };
      }];
      limits_config.retention_period = "90d";
      compactor = {
        working_directory = "${config.services.loki.dataDir}/compactor";
        retention_enabled = true;
        delete_request_store = "filesystem";
      };
      analytics.reporting_enabled = false;
    };
  };

  services.alloy = {
    enable = true;
    extraFlags = [
      "--disable-reporting"
      "--server.http.listen-addr=${local}:${toString ports.alloy}"
    ];
    configPath = pkgs.writeText "config.alloy" ''
      loki.write "local" {
        endpoint {
          url = "http://${local}:${toString ports.loki}/loki/api/v1/push"
        }
      }

      loki.relabel "journal" {
        forward_to = []
        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
        }
        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }
      }

      loki.source.journal "journal" {
        max_age       = "24h"
        relabel_rules = loki.relabel.journal.rules
        labels        = { job = "journal", host = "${config.networking.hostName}" }
        forward_to    = [loki.write.local.receiver]
      }

      // One file per sender, see syslog.nix
      local.file_match "remote" {
        path_targets = [{ __path__ = "/var/log/remote/*.log", job = "syslog" }]
      }

      loki.source.file "remote" {
        targets    = local.file_match.remote.targets
        forward_to = [loki.process.remote.receiver]
      }

      loki.process "remote" {
        stage.regex {
          source     = "filename"
          expression = "/var/log/remote/(?P<host>.+)\\.log$"
        }
        stage.labels {
          values = { host = "" }
        }
        stage.label_drop {
          values = ["filename"]
        }
        forward_to = [loki.write.local.receiver]
      }
    '';
  };

  services.grafana = {
    enable = true;
    # Not built in any more since Grafana 13. By default Grafana downloads them by
    # itself at every new start; here they come from nixpkgs.
    declarativePlugins = with pkgs.grafanaPlugins; [ prometheus loki ];
    settings = {
      server = {
        http_addr = "0.0.0.0";
        http_port = ports.grafana;
      };
      security = {
        admin_user = "admin";
        admin_password = "$__file{${config.sops.secrets.grafana_admin_password.path}}";
        secret_key = "$__file{${config.sops.secrets.grafana_secret_key.path}}";
      };
      plugins.preinstall_disabled = true;
      users.default_theme = "system";
      dashboards.default_home_dashboard_path = "${dashboards}/ueberblick.json";
      analytics = {
        reporting_enabled = false;
        check_for_updates = false;
        check_for_plugin_updates = false;
      };
    };
    provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          uid = "prometheus";
          type = "prometheus";
          url = "http://${local}:${toString ports.prometheus}";
          isDefault = true;
          jsonData.timeInterval = "30s";
        }
        {
          name = "Loki";
          uid = "loki";
          type = "loki";
          url = "http://${local}:${toString ports.loki}";
        }
      ];
      dashboards.settings.providers = [{
        name = "flexos";
        options.path = dashboards;
      }];
    };
  };

  # Not for the internet.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp -s ${private.lanSubnet}0/24 --dport ${toString ports.grafana} -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -i wg0 --dport ${toString ports.grafana} -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -i tailscale0 --dport ${toString ports.grafana} -j nixos-fw-accept
  '';
}
