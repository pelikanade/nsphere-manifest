{ config, ... }:
{
  fileSystems."/persist".neededForBoot = true;

  preservation = {
    enable = true;
    preserveAt."/persist" = {
      files = [
        {
          file = "/etc/machine-id";
          inInitrd = true;
          mode = "0444";
        }
      ];
      directories = [
        {
          directory = "/etc/ssh";
          inInitrd = true;
        }
        {
          directory = "/var/lib/nixos";
          inInitrd = true;
        }
        {
          directory = "/var/lib/systemd";
          inInitrd = true;
        }
        "/var/log"
      ];
    };
  };
  boot = {
    kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
    zswap.enable = true;
  };
  services = {
    prometheus.exporters.node = {
      enable = true;
      enabledCollectors = [ "systemd" ];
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

  systemd = {
    # The machine ID is already backed by the persistent file in the initrd.
    suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];

    # A timer that starts reboot.target directly allows late sysfs jobs to
    # cancel shutdown. systemctl submits the reboot as an irreversible job.
    services.daily-reboot = {
      description = "Request a system reboot";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${config.systemd.package}/bin/systemctl --no-block reboot";
      };
    };

    timers.daily-reboot = {
      description = "Reboot daily at 05:00 local time";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 05:00:00";
        AccuracySec = "1s";
        Persistent = false;
      };
    };
  };

  nix = {
    channel.enable = false;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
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
