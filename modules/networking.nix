{ config, lib, pkgs, ... }:

let
  # Update these IPs to match your LAN plan (DHCP reservations recommended).
  nodes = {
    "pi-master-1"  = "192.168.1.200";
    "pi-worker-1"  = "192.168.1.201";
    "pi-worker-2"  = "192.168.1.202";
    "pi-worker-3"  = "192.168.1.203";
    "pi-worker-4"  = "192.168.1.204";
    "r630-storage" = "192.168.1.205";
  };

  clusterNodes = builtins.attrValues nodes;
  clusterSources = clusterNodes ++ [ "10.42.0.0/16" ];
in
{
  # Prefer networkd on servers
  networking.useNetworkd = true;
  systemd.network.enable = true;
  networking.useDHCP = false;

  # Wired ethernet is commonly `end0` on NixOS Pi images, but may be `eth0`
  # depending on predictable interface naming.
  systemd.network.networks."10-lan" = {
    matchConfig.Name = "end0 eth0";
    # Static per-node IPs (default for this repo). To use DHCP instead, comment
    # out `address`/`gateway`/`dns` and set `networkConfig.DHCP = "yes";`.
    networkConfig.DHCP = "no";
    # Advertise `${networking.hostName}.local` via mDNS (systemd-resolved).
    networkConfig.MulticastDNS = "yes";
    address = [ "${nodes.${config.networking.hostName}}/24" ];
    gateway = [ "192.168.1.1" ];
    # Prefer the HA cluster DNS pair (Blocky on pi-master-1 + pi-worker-1).
    dns = lib.mkDefault [ nodes."pi-master-1" nodes."pi-worker-1" ];
  };

  # Simple name resolution without depending on LAN DNS
  networking.extraHosts =
    lib.concatStringsSep "\n" (lib.mapAttrsToList (name: ip: "${ip} ${name}") nodes);

  networking.firewall = {
    enable = true;

    # Only expose LAN-facing services globally; cluster-internal ports
    # (kubelet, VXLAN, MetalLB memberlist, etcd, apiserver) are restricted by source IP.
    allowedTCPPorts = [
      22      # ssh
      80      # ingress HTTP
      443     # ingress HTTPS
      30022   # GitLab SSH NodePort
    ];

    allowedUDPPorts = [
      5353    # mDNS (hostname.local discovery)
    ];

    extraCommands =
      (lib.concatMapStringsSep "\n" (src: ''
        iptables -A nixos-fw -p tcp -s ${src} --dport 10250 -j nixos-fw-accept
      '') clusterSources)
      + "\n"
      + (lib.concatMapStringsSep "\n" (src: ''
        iptables -A nixos-fw -p udp -s ${src} --dport 8472 -j nixos-fw-accept
        iptables -A nixos-fw -p tcp -s ${src} --dport 7946 -j nixos-fw-accept
        iptables -A nixos-fw -p udp -s ${src} --dport 7946 -j nixos-fw-accept
      '') clusterNodes);
  };
}
