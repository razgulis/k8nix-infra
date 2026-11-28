{ config, lib, pkgs, ... }:

let
  # Peer Blocky DNS server for HA failover without looping back through the router (192.168.1.1).
  peerDns =
    if config.networking.hostName == "pi-master-1"
    then "192.168.1.201"
    else "192.168.1.200";

  # Cluster nodes + k3s pod CIDR allowed to scrape Blocky's HTTP metrics/API port (:4000).
  metricsAllowedSources = [
    "192.168.1.200"
    "192.168.1.201"
    "192.168.1.202"
    "192.168.1.203"
    "192.168.1.204"
    "192.168.1.205"
    "10.42.0.0/16"
  ];
in
{
  # `systemd-resolved` binds to 127.0.0.53:53 by default, which prevents Blocky
  # from binding to :53. Keep resolved for mDNS, but disable the DNS stub on
  # hosts that run Blocky.
  services.resolved.settings.Resolve.DNSStubListener = lib.mkDefault "no";

  # Use local Blocky first and fail over to the peer Blocky node (never the
  # gateway, which forwards LAN DNS back to Blocky and could cause a loop).
  networking.nameservers = lib.mkForce [ "127.0.0.1" peerDns ];
  systemd.network.networks."10-lan".dns = lib.mkForce [ peerDns ];

  services.blocky = {
    enable = true;
    enableConfigCheck = true;
    settings = {
      ports = {
        dns = 53;
        http = 4000;
      };

      # LAN/WAN is IPv4-only; avoid futile IPv6 upstream and blocklist dials.
      connectIPVersion = "v4";

      upstreams = {
        init.strategy = "fast";
        strategy = "parallel_best";
        timeout = "3s";
        groups.default = [
          "tcp-tls:one.one.one.one:853"
          "tcp-tls:dns.quad9.net:853"
          "https://cloudflare-dns.com/dns-query"
          "https://dns.quad9.net/dns-query"
        ];
      };

      bootstrapDns = [
        {
          upstream = "tcp-tls:one.one.one.one:853";
          ips = [ "1.1.1.1" "1.0.0.1" ];
        }
        {
          upstream = "tcp-tls:dns.quad9.net:853";
          ips = [ "9.9.9.9" "149.112.112.112" ];
        }
      ];

      dnssec = {
        validate = true;
      };

      ede = {
        enable = true;
      };

      # Prevent external DNS records from resolving to private/loopback IPs.
      # Does not affect customDNS (*.k8nix).
      rebindingProtection = {
        enable = true;
      };

      # Protect against runaway LAN devices or DNS floods while leaving plenty
      # of headroom for router-forwarded home traffic.
      rateLimit = {
        enable = true;
        rate = 150;
        burst = 300;
        allowlist = [ "127.0.0.1" "::1" ];
      };

      blocking = {
        denylists = {
          ads = [ "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts" ];
          special = [ "file:///etc/blocky/custom-block-list.txt" ];
        };
        clientGroupsBlock = {
          default = [ "ads" "special" ];
        };
        loading = {
          strategy = "fast";
          refreshPeriod = "4h";
          downloads = {
            timeout = "30s";
            attempts = 5;
            cooldown = "10s";
            cachePath = "/var/cache/blocky/lists";
          };
        };
      };

      caching = {
        prefetching = true;
        minTime = "5m";
        maxTime = "30m";
        cacheTimeNegative = "5m";
      };

      customDNS = {
        customTTL = "1h";
        mapping = {
          "gitlab.k8nix" = "192.168.1.254";
          "grafana.k8nix" = "192.168.1.254";
          "prometheus.k8nix" = "192.168.1.254";
          "minio.k8nix" = "192.168.1.254";
          "minio-api.k8nix" = "192.168.1.254";
        };
      };

      # Expose Prometheus metrics and 24h in-memory stats without logging every
      # home DNS query to journald or exposing Go pprof endpoints.
      prometheus = {
        enable = true;
        path = "/metrics";
        enableClientLabel = true;
      };
      statistics.enable = true;
      pprof.enable = false;
      queryLog.type = "none";
    };
  };

  # Ensure network is up before initial list downloads and provide a writable
  # cache directory under ProtectSystem=strict + DynamicUser=true.
  systemd.services.blocky = {
    after = [ "network-online.target" ];
    serviceConfig.CacheDirectory = "blocky";
  };

  environment.etc."blocky/custom-block-list.txt".source =
    ./custom-block-list.txt;

  # Serve DNS on :53, and restrict HTTP (:4000, which also hosts Blocky's REST
  # control API) to cluster nodes and pods only.
  networking.firewall.allowedTCPPorts = lib.mkAfter [ 53 ];
  networking.firewall.allowedUDPPorts = lib.mkAfter [ 53 ];
  networking.firewall.extraCommands = lib.concatMapStringsSep "\n" (src: ''
    iptables -A nixos-fw -p tcp -s ${src} --dport 4000 -j nixos-fw-accept
  '') metricsAllowedSources;
}
