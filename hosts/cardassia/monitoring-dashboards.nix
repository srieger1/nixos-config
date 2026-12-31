# Grafana dashboards, generated as JSON files into one directory.
# Changes made in the web UI cannot be saved; edit here instead.
{ lib, pkgs }:

let
  prom = { type = "prometheus"; uid = "prometheus"; };
  loki = { type = "loki"; uid = "loki"; };

  target = i: q: {
    refId = "Q${toString i}";
    expr = q.expr;
    legendFormat = q.legend or "";
    instant = q.instant or false;
    range = !(q.instant or false);
  };

  panel = { title, type ? "timeseries", w ? 12, h ? 8, unit ? "short", queries
          , ds ? prom, defaults ? { }, options ? { }, extra ? { } }: {
    inherit title type options;
    datasource = ds;
    gridPos = { inherit w h; x = 0; y = 0; };
    fieldConfig = { defaults = { inherit unit; } // defaults; overrides = [ ]; };
    targets = lib.imap0 (i: q: target i q // { datasource = ds; }) queries;
  } // extra;

  # Places the panels left to right, wrapping at 24 columns.
  layout = panels: (lib.foldl' (s: p:
    let
      g = p.gridPos;
      wrap = s.x + g.w > 24;
      x = if wrap then 0 else s.x;
      y = if wrap then s.y + s.rowH else s.y;
    in {
      x = x + g.w;
      inherit y;
      rowH = if wrap then g.h else lib.max s.rowH g.h;
      out = s.out ++ [ (p // { id = lib.length s.out + 1; gridPos = g // { inherit x y; }; }) ];
    }) { x = 0; y = 0; rowH = 0; out = [ ]; } panels).out;

  dashboard = { uid, title, panels, from ? "now-24h", refresh ? "1m", templating ? [ ] }: {
    inherit uid title refresh;
    schemaVersion = 39;
    timezone = "browser";
    time = { inherit from; to = "now"; };
    templating.list = templating;
    tags = [ "flexos" ];
    links = [{ type = "dashboards"; tags = [ "flexos" ]; title = "Dashboards"; asDropdown = false; includeVars = false; keepTime = true; }];
    panels = layout panels;
  };

  steps = list: { mode = "absolute"; steps = list; };
  zeroIsGood = steps [ { color = "green"; value = null; } { color = "red"; value = 1; } ];
  upDown = {
    mappings = [{
      type = "value";
      options = {
        "0" = { text = "weg"; color = "red"; };
        "1" = { text = "ok"; color = "green"; };
      };
    }];
    thresholds = steps [ { color = "red"; value = null; } { color = "green"; value = 1; } ];
  };
  used = {
    min = 0;
    max = 1;
    thresholds = steps [
      { color = "green"; value = null; }
      { color = "orange"; value = 0.85; }
      { color = "red"; value = 0.93; }
    ];
  };
  last = { reduceOptions = { calcs = [ "lastNotNull" ]; fields = ""; values = false; }; };
  background = last // { colorMode = "background"; graphMode = "none"; textMode = "value_and_name"; };
  table = { legend = { displayMode = "table"; placement = "bottom"; calcs = [ "mean" "max" ]; }; tooltip = { mode = "multi"; sort = "desc"; }; };

  lossAxis = { min = 0; decimals = 1; custom.axisSoftMax = 0.05; };
  latency = "rate(smokeping_response_duration_seconds_sum[2m]) / rate(smokeping_response_duration_seconds_count[2m])";
  loss = window: "clamp_min(1 - rate(smokeping_response_duration_seconds_count[${window}]) / rate(smokeping_requests_total[${window}]), 0)";
  diskUsed = ''1 - node_filesystem_avail_bytes{fstype="ext4",mountpoint!="/media/iTunes",mountpoint!~"/nix/store|/var/lib/containers.*"} / node_filesystem_size_bytes'';

  boards = {
    ueberblick = dashboard {
      uid = "ueberblick";
      title = "Überblick";
      panels = [
        (panel { title = "Offene Alarme"; type = "stat"; w = 4; h = 5; options = last // { colorMode = "background"; graphMode = "none"; };
          defaults.thresholds = zeroIsGood;
          queries = [ { expr = ''count(ALERTS{alertstate="firing"}) or vector(0)''; instant = true; } ]; })
        (panel { title = "Verfügbarkeit Internet, 30 Tage"; type = "stat"; w = 5; h = 5; unit = "percentunit"; options = last // { colorMode = "value"; graphMode = "none"; };
          defaults = { decimals = 3; thresholds = steps [ { color = "red"; value = null; } { color = "orange"; value = 0.99; } { color = "green"; value = 0.999; } ]; };
          queries = [ { expr = ''avg_over_time((max(rate(smokeping_response_duration_seconds_count{ziel=~"Cloudflare|Google|Quad9"}[1m])) > bool 0)[30d:1m])''; instant = true; } ]; })
        (panel { title = "Dienste"; type = "stat"; w = 15; h = 5; options = background; defaults = upDown;
          queries = [ { expr = "probe_success"; legend = "{{ziel}}"; instant = true; } ]; })
        (panel { title = "Alarme"; type = "table"; w = 24; h = 4; defaults.noValue = "keine";
          queries = [ { expr = ''ALERTS{alertstate="firing"}''; instant = true; } ];
          extra = {
            targets = [{ refId = "A"; datasource = prom; expr = ''ALERTS{alertstate="firing"}''; instant = true; range = false; format = "table"; }];
            transformations = [{ id = "organize"; options.excludeByName = { Time = true; Value = true; "__name__" = true; alertstate = true; job = true; state = true; type = true; source = true; }; }];
          }; })
        (panel { title = "Antwortzeit"; unit = "s"; options = table; queries = [ { expr = latency; legend = "{{ziel}}"; } ]; })
        (panel { title = "Paketverlust"; unit = "percentunit"; options = table; defaults = lossAxis; queries = [ { expr = loss "5m"; legend = "{{ziel}}"; } ]; })
        (panel { title = "Platten"; type = "bargauge"; w = 12; h = 7; unit = "percentunit"; defaults = used; options = last // { orientation = "horizontal"; displayMode = "basic"; };
          queries = [ { expr = diskUsed; legend = "{{mountpoint}}"; instant = true; } ]; })
        # linkding and collabora write everything to stderr, which the journal
        # takes for errors; from collabora only lines it calls errors itself.
        (panel { title = "Fehler im Journal"; w = 12; h = 7; ds = loki;
          defaults.custom = { drawStyle = "bars"; fillOpacity = 60; stacking.mode = "normal"; };
          extra.interval = "5m";
          queries = [
            { expr = ''sum by (unit) (count_over_time({job="journal", unit!~"linkding.service|podman-collabora.service|user@.*", level=~"error|crit.*|alert|emerg.*"}[$__interval]))''; legend = "{{unit}}"; }
            { expr = ''sum by (unit) (count_over_time({job="journal", unit="podman-collabora.service"} |~ `\] +(ERR|FTL) ` [$__interval]))''; legend = "{{unit}}"; }
          ]; })
      ];
    };

    internet = dashboard {
      uid = "internet";
      title = "Internet";
      panels = [
        (panel { title = "Antwortzeit (Mittel)"; w = 24; h = 9; unit = "s"; options = table; queries = [ { expr = latency; legend = "{{ziel}}"; } ]; })
        (panel { title = "Antwortzeit (langsamste 5 %)"; unit = "s"; options = table;
          queries = [ { expr = "histogram_quantile(0.95, sum by (le, ziel) (rate(smokeping_response_duration_seconds_bucket[5m])))"; legend = "{{ziel}}"; } ]; })
        (panel { title = "Paketverlust"; unit = "percentunit"; options = table; defaults = lossAxis; queries = [ { expr = loss "2m"; legend = "{{ziel}}"; } ]; })
        (panel { title = "Verbindungsaufbau (TCP)"; unit = "s"; options = table; queries = [ { expr = ''probe_duration_seconds{job="tcp"}''; legend = "{{ziel}}"; } ]; })
        (panel { title = "DNS-Antwortzeit"; unit = "s"; options = table; queries = [ { expr = ''probe_duration_seconds{job="dns"}''; legend = "{{ziel}}"; } ]; })
        (panel { title = "Erreichbar"; type = "state-timeline"; w = 24; h = 9; defaults = upDown; options = { showValue = "never"; mergeValues = true; };
          queries = [ { expr = ''probe_success{job=~"tcp|dns"}''; legend = "{{ziel}}"; } ]; })
      ];
    };

    dienste = dashboard {
      uid = "dienste";
      title = "Dienste";
      panels = [
        (panel { title = "Erreichbar"; type = "state-timeline"; w = 24; h = 10; defaults = upDown; options = { showValue = "never"; mergeValues = true; };
          queries = [ { expr = ''probe_success{job="http"}''; legend = "{{ziel}}"; } ]; })
        (panel { title = "Antwortzeit"; unit = "s"; options = table; queries = [ { expr = ''probe_duration_seconds{job="http"}''; legend = "{{ziel}}"; } ]; })
        (panel { title = "Zertifikat gültig noch"; type = "bargauge"; unit = "s"; options = last // { orientation = "horizontal"; displayMode = "basic"; };
          defaults = { min = 0; thresholds = steps [ { color = "red"; value = null; } { color = "orange"; value = 1209600; } { color = "green"; value = 2160000; } ]; };
          queries = [ { expr = ''probe_ssl_earliest_cert_expiry - time()''; legend = "{{ziel}}"; instant = true; } ]; })
      ];
    };

    cardassia = dashboard {
      uid = "cardassia";
      title = "cardassia";
      panels = [
        (panel { title = "CPU"; unit = "percentunit"; defaults = { min = 0; max = 1; };
          queries = [ { expr = ''1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))''; legend = "belegt"; } { expr = ''avg(rate(node_cpu_seconds_total{mode="iowait"}[5m]))''; legend = "wartet auf Platte"; } ]; })
        (panel { title = "Arbeitsspeicher"; unit = "bytes"; defaults.min = 0;
          queries = [ { expr = "node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes"; legend = "belegt"; } { expr = "node_memory_MemTotal_bytes"; legend = "gesamt"; } ]; })
        (panel { title = "Platten belegt"; unit = "percentunit"; options = table; defaults = { min = 0; max = 1; }; queries = [ { expr = diskUsed; legend = "{{mountpoint}}"; } ]; })
        (panel { title = "Platten: Lesen / Schreiben"; unit = "Bps"; options = table;
          queries = [ { expr = ''rate(node_disk_read_bytes_total{device=~"sd.*"}[5m])''; legend = "{{device}} lesen"; } { expr = ''-rate(node_disk_written_bytes_total{device=~"sd.*"}[5m])''; legend = "{{device}} schreiben"; } ]; })
        (panel { title = "Netzwerk"; unit = "bps"; options = table;
          queries = [ { expr = ''8 * rate(node_network_receive_bytes_total{device=~"ens18|wg0|tailscale0"}[5m])''; legend = "{{device}} rein"; } { expr = ''-8 * rate(node_network_transmit_bytes_total{device=~"ens18|wg0|tailscale0"}[5m])''; legend = "{{device}} raus"; } ]; })
        (panel { title = "Letzter Start der Backups"; type = "stat"; unit = "dateTimeFromNow"; options = background // { colorMode = "none"; };
          queries = [ { expr = ''1000 * node_systemd_timer_last_trigger_seconds{name=~"(borgbackup|restic|backup|postgresqlBackup|nixos-upgrade).*"}''; legend = "{{name}}"; instant = true; } ]; })
      ];
    };

    logs = dashboard {
      uid = "logs";
      title = "Logs";
      from = "now-6h";
      refresh = "";
      templating = [
        { name = "host"; label = "Gerät"; type = "query"; datasource = loki; query = { label = "host"; stream = ""; type = 1; refId = "h"; }; includeAll = true; allValue = ".+"; multi = true; refresh = 2; current = { text = "All"; value = "$__all"; }; }
        { name = "unit"; label = "Dienst"; type = "query"; datasource = loki; query = { label = "unit"; stream = ""; type = 1; refId = "u"; }; includeAll = true; allValue = ".*"; multi = true; refresh = 2; current = { text = "All"; value = "$__all"; }; }
        { name = "suche"; label = "Suche"; type = "textbox"; query = ""; current = { text = ""; value = ""; }; }
      ];
      panels = [
        (panel { title = "Zeilen"; w = 24; h = 6; ds = loki; defaults.custom = { drawStyle = "bars"; fillOpacity = 60; stacking.mode = "normal"; };
          queries = [ { expr = ''sum by (host) (count_over_time({host=~"$host", unit=~"$unit"} |~ `(?i)$suche` [$__interval]))''; legend = "{{host}}"; } ]; })
        (panel { title = "Logs"; type = "logs"; w = 24; h = 22; ds = loki; options = { showTime = true; wrapLogMessage = true; enableLogDetails = true; sortOrder = "Descending"; dedupStrategy = "none"; };
          queries = [ { expr = ''{host=~"$host", unit=~"$unit"} |~ `(?i)$suche`''; } ]; })
      ];
    };
  };
in
pkgs.linkFarm "grafana-dashboards" (lib.mapAttrsToList (n: d: {
  name = "${n}.json";
  path = pkgs.writeText "${n}.json" (builtins.toJSON d);
}) boards)
