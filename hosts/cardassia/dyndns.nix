# DynDNS record in our own zone at Hetzner, in addition to ddclient.
#
# Not done with ddclient: its hetzner protocol (4.0) only speaks the old
# dns.hetzner.com API; the token used for ACME belongs to the Cloud API.
# Zone and name are in private.nix.
{ config, lib, pkgs, private, ... }:

{
  systemd.services.dyndns-hetzner = {
    description = "Update the DynDNS record at Hetzner";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    startAt = "*:0/5";
    path = with pkgs; [ curl jq iproute2 gawk ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      # HETZNER_API_TOKEN=..., read by systemd as root
      EnvironmentFile = config.sops.secrets.hetzner_api_key.path;
    };
    script = ''
      api=https://api.hetzner.cloud/v1/zones/${private.dyndns.zone}/rrsets
      name=${private.dyndns.name}

      # Header via stdin: the token must not show up in the process list.
      call() {
        printf 'Authorization: Bearer %s\n' "$HETZNER_API_TOKEN" \
          | curl -sS -m 20 -H @- -H 'Content-Type: application/json' "$@"
      }

      update() { # type address
        local cur records
        records=$(jq -nc --arg v "$2" '[{value: $v}]')
        cur=$(call -w '\n%{http_code}' "$api/$name/$1")
        case "''${cur##*$'\n'}" in
          200)
            [ "$(jq -r '[.rrset.records[].value] | join(" ")' <<<"''${cur%$'\n'*}")" = "$2" ] && return 0
            call --fail-with-body -o /dev/null -d "{\"records\":$records}" "$api/$name/$1/actions/set_records"
            ;;
          404)
            call --fail-with-body -o /dev/null -d "{\"name\":\"$name\",\"type\":\"$1\",\"ttl\":60,\"records\":$records}" "$api"
            ;;
          *) echo "$1: unexpected API answer ''${cur##*$'\n'}" >&2; return 1 ;;
        esac
        echo "$1 updated"
      }

      rc=0
      v4=$(curl -4 -sS -m 15 https://ip.hetzner.com || true)
      if [[ $v4 =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then update A "$v4" || rc=1
      else echo "no public IPv4 found" >&2; rc=1; fi

      # the stable global address, neither the temporary ones nor the ULA
      v6=$(ip -6 -o addr show dev ens18 scope global -temporary -deprecated \
        | awk '{ sub(/\/.*/, "", $4); if ($4 ~ /^[23]/) { print $4; exit } }')
      if [ -n "$v6" ]; then update AAAA "$v6" || rc=1
      else echo "no public IPv6 found" >&2; rc=1; fi
      exit $rc
    '';
  };
}
