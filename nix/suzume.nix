{ config, modulesPath, ... }:
{
  imports = [
    ./server.nix
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  system.stateVersion = "26.11";
  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;

  nix.settings.substituters = [
    "https://mirror.sjtu.edu.cn/nix-channels/store?priority=10"
    "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store?priority=20"
  ];

  hardware.cpu.amd.updateMicrocode = config.hardware.enableRedistributableFirmware;
  boot = {
    loader = {
      systemd-boot.enable = true;
      systemd-boot.configurationLimit = 5;
      efi.canTouchEfiVariables = true;
    };
    initrd.availableKernelModules = [
      "nvme"
      "xhci_pci"
      "thunderbolt"
      "usbhid"
      "usb_storage"
      "sd_mod"
    ];
    initrd.kernelModules = [ "dm-snapshot" ];
    kernelModules = [ "kvm-amd" ];
  };

  disko.devices.nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      "size=4G"
      "mode=0755"
    ];
  };

  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-eui.0000000000000000a428b701b6c8008a";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          type = "EF00";
          size = "1G";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        swap = {
          size = "32G";
          content.type = "swap";
        };
        nix = {
          size = "96G";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/nix";
          };
        };
        persist = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "xfs";
            mountpoint = "/persist";
            mountOptions = [ "pquota" ];
          };
        };
      };
    };
  };

  preservation.preserveAt."/persist".directories = [
    "/etc/rancher"
    "/var/lib/rancher"
    {
      directory = "/var/lib/cni";
      mode = "0700";
    }
    {
      directory = "/var/lib/kubelet";
      mode = "0750";
    }
  ];
  systemd.services.k3s.unitConfig.RequiresMountsFor = [
    "/etc/rancher"
    "/var/lib/rancher"
    "/var/lib/kubelet"
    "/var/lib/cni"
  ];

  systemd.settings.Manager = {
    RuntimeWatchdogSec = "20s";
    RebootWatchdogSec = "30s";
    KExecWatchdogSec = "1m";
  };

  networking = {
    hostName = "suzume";
    domain = "home.arpa";
    enableIPv6 = false;
    useDHCP = false;
    interfaces.enp3s0.ipv4.addresses = [
      {
        address = "10.0.0.21";
        prefixLength = 24;
      }
    ];
    defaultGateway = {
      address = "10.0.0.2";
      interface = "enp3s0";
    };
    nameservers = [ "10.0.0.3" ];
    firewall = {
      enable = true;
      # Cilium routes marked Envoy traffic through loopback, which fails the
      # firewall's mark-aware reverse path check even in loose mode.
      checkReversePath = false;
      # Cilium forwards pod traffic via the host device and pod veth pairs.
      trustedInterfaces = [
        "cilium_host"
        "lxc+"
      ];
      # Limit the HTTP Gateway and K3s API to the LAN on the physical interface.
      extraCommands = ''
        iptables -w -A nixos-fw -i enp3s0 -s 10.0.0.0/24 -p tcp -m multiport --dports 80,6443 -j nixos-fw-accept
      '';
    };
  };

  services = {
    prometheus.exporters.smartctl.enable = true;

    k3s = {
      enable = true;
      role = "server";
      # Cilium provides the CNI, policy enforcement and service routing.
      extraFlags = [
        "--flannel-backend=none"
        "--disable-network-policy"
        "--disable-kube-proxy"
        "--disable=traefik"
      ];
    };
  };
}
