{ config, modulesPath, ... }:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  system.stateVersion = "26.11";
  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;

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
    kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
    zswap.enable = true;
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
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "xfs";
            mountpoint = "/";
            mountOptions = [ "pquota" ];
          };
        };
      };
    };
  };

  swapDevices = [
    {
      device = "/swapfile";
      size = 32 * 1024;
    }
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
    prometheus.exporters = {
      node = {
        enable = true;
        enabledCollectors = [ "systemd" ];
      };
      smartctl.enable = true;
    };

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

    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOOz0CMmkGSXv4H77rmrmvadltAlwAZeVimxGoUAfArs"
  ];

  time.timeZone = "Asia/Shanghai";
  i18n.defaultLocale = "en_US.UTF-8";

  nix = {
    channel.enable = false;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      substituters = [
        "https://mirror.sjtu.edu.cn/nix-channels/store?priority=10"
        "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store?priority=20"
      ];
      extra-substituters = [ "https://nix-community.cachix.org" ];
      trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
      trusted-users = [ "@wheel" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
  };

  documentation = {
    man.enable = false;
    dev.enable = false;
    doc.enable = false;
    nixos.enable = false;
  };
  fonts.fontconfig.enable = false;
}
