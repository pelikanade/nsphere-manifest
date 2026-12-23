{ modulesPath, ... }:
{
  imports = [
    ./server.nix
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  system.stateVersion = "26.11";
  nixpkgs.hostPlatform = "x86_64-linux";

  boot = {
    initrd.availableKernelModules = [ "sd_mod" ];
    loader.grub = {
      enable = true;
      configurationLimit = 5;
    };
  };

  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0-0-0-0";
    content = {
      type = "gpt";
      partitions = {
        # GRUB embeds its core image here on this BIOS-only VM.
        boot = {
          size = "1M";
          type = "EF02";
        };
        grub = {
          size = "768M";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/boot";
          };
        };
        swap = {
          size = "2G";
          content.type = "swap";
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            # Keep the root on disk to leave RAM available to services.
            subvolumes = {
              "/rootfs".mountpoint = "/";
              "/nix".mountpoint = "/nix";
              "/persist".mountpoint = "/persist";
            };
          };
        };
      };
    };
  };

  networking = {
    hostName = "edge";
    domain = "nvirellia.im";
    useDHCP = false;
    enableIPv6 = false;
    interfaces.ens3.ipv4.addresses = [
      {
        address = "203.88.112.220";
        prefixLength = 24;
      }
    ];
    defaultGateway = {
      address = "203.88.112.1";
      interface = "ens3";
    };
    nameservers = [
      "8.8.8.8"
      "8.8.4.4"
    ];
  };

  services.prometheus.exporters.node.listenAddress = "127.0.0.1";
}
