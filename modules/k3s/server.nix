{ config, lib, pkgs, ... }:

let
  hasK3sTokenSecret = builtins.pathExists ../../secrets/k3s-token.age;
  clusterNodes = [
    "192.168.1.200"
    "192.168.1.201"
    "192.168.1.202"
    "192.168.1.203"
    "192.168.1.204"
    "192.168.1.205"
  ];
in
{
  warnings =
    lib.optional (!hasK3sTokenSecret)
      "k8nix: secrets/k3s-token.age not found; using placeholder /etc/k3s/token.";

  services.k3s = {
    enable = true;
    # Pin the k3s minor series so flake.lock updates don't skip Kubernetes minor versions.
    package = lib.mkDefault pkgs.k3s_1_34;
    role = "server";
    clusterInit = true;

    tokenFile = if hasK3sTokenSecret then "/run/agenix/k3s-token" else "/etc/k3s/token";

    # Optional opinionated defaults
    extraFlags = lib.concatStringsSep " " [
      "--write-kubeconfig-mode=0640"
      "--write-kubeconfig-group=wheel"
      "--disable=traefik"
      "--disable=servicelb"
      "--flannel-backend=vxlan"
      # If you later add MetalLB, you usually want servicelb disabled.
    ];
  };

  # Restrict control-plane ports to the server node only:
  # - 6443 (kube-apiserver): home LAN (nodes + admin workstations) and pod CIDR
  # - 2379/2380 (etcd): cluster nodes only
  networking.firewall.extraCommands =
    ''
      iptables -A nixos-fw -p tcp -s 192.168.1.0/24 --dport 6443 -j nixos-fw-accept
      iptables -A nixos-fw -p tcp -s 10.42.0.0/16 --dport 6443 -j nixos-fw-accept
    ''
    + lib.concatMapStringsSep "\n" (src: ''
      iptables -A nixos-fw -p tcp -s ${src} --dport 2379 -j nixos-fw-accept
      iptables -A nixos-fw -p tcp -s ${src} --dport 2380 -j nixos-fw-accept
    '') clusterNodes;

  # Keep bootstrap convenience when no encrypted token exists, and clean up any
  # stale placeholder token once agenix is active.
  systemd.tmpfiles.rules = (if hasK3sTokenSecret then [
    "r /etc/k3s/token - - - - -"
  ] else [
    "f /etc/k3s/token 0600 root root - CHANGEME_SUPER_SECRET_TOKEN"
  ]) ++ [
    "d /var/lib/rancher/k3s/server/manifests 0755 root root - -"
    "L+ /var/lib/rancher/k3s/server/manifests/readonly-kubeconfig-rbac.yaml - - - - /etc/k3s/readonly-kubeconfig-rbac.yaml"
    "d /home/admin/.kube 0700 admin users - -"
    "L+ /home/admin/.kube/config - - - - /etc/rancher/k3s/k3s.yaml"
  ];

  age.secrets = lib.mkIf hasK3sTokenSecret {
    k3s-token = {
      file = ../../secrets/k3s-token.age;
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };

  # Helpful to manage from the master
  environment.systemPackages = with pkgs; [
    kubectl
  ];

  # Make `kubectl` work out-of-the-box on the master.
  environment.sessionVariables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";

  # Apply read-only kubeconfig RBAC on the server (used by workers).
  environment.etc."k3s/readonly-kubeconfig-rbac.yaml".text = ''
    apiVersion: v1
    kind: ServiceAccount
    metadata:
      name: readonly-kubeconfig
      namespace: kube-system
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRole
    metadata:
      name: node-reader
    rules:
    - apiGroups: [""]
      resources: ["nodes"]
      verbs: ["get", "list", "watch"]
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRoleBinding
    metadata:
      name: readonly-kubeconfig-nodes
    subjects:
    - kind: ServiceAccount
      name: readonly-kubeconfig
      namespace: kube-system
    roleRef:
      apiGroup: rbac.authorization.k8s.io
      kind: ClusterRole
      name: node-reader
  '';
}
