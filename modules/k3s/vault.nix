{ config, lib, pkgs, ... }:

{
  # Keep Vault under k3s server manifests so platform secrets infrastructure
  # is managed from the infra repository.
  systemd.tmpfiles.rules = [
    "d /var/lib/rancher/k3s/server/manifests 0755 root root - -"
    "L+ /var/lib/rancher/k3s/server/manifests/vault.yaml - - - - /etc/k3s/vault.yaml"
  ];

  environment.etc."k3s/vault.yaml".text = ''
    apiVersion: v1
    kind: Namespace
    metadata:
      name: vault
      labels:
        pod-security.kubernetes.io/enforce: baseline
        pod-security.kubernetes.io/audit: restricted
        pod-security.kubernetes.io/warn: restricted
    ---
    apiVersion: helm.cattle.io/v1
    kind: HelmChart
    metadata:
      name: vault
      namespace: kube-system
    spec:
      repo: https://helm.releases.hashicorp.com
      chart: vault
      version: "0.34.1"
      targetNamespace: vault
      createNamespace: true
      valuesContent: |-
        global:
          authDelegator:
            enabled: true
        injector:
          enabled: false
        server:
          standalone:
            enabled: true
            config: |-
              ui = true
              listener "tcp" {
                tls_disable = 1
                address = "[::]:8200"
                cluster_address = "[::]:8201"
              }
              storage "raft" {
                path = "/vault/data"
              }
          dataStorage:
            enabled: true
            size: 10Gi
            storageClass: zfs-reliable
        ui:
          enabled: true
    ---
    apiVersion: networking.k8s.io/v1
    kind: NetworkPolicy
    metadata:
      name: default-deny-ingress
      namespace: vault
    spec:
      podSelector: {}
      policyTypes:
      - Ingress
    ---
    apiVersion: networking.k8s.io/v1
    kind: NetworkPolicy
    metadata:
      name: allow-vault-ingress
      namespace: vault
    spec:
      podSelector:
        matchLabels:
          app.kubernetes.io/name: vault
      policyTypes:
      - Ingress
      ingress:
      - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: external-secrets
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: monitoring
        ports:
        - protocol: TCP
          port: 8200
      - from:
        - podSelector: {}
        ports:
        - protocol: TCP
          port: 8200
        - protocol: TCP
          port: 8201
  '';
}
