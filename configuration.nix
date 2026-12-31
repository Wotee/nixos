{ config, pkgs, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./ha-configs/water.nix
      ./ha-configs/investments.nix
      ./ha-configs/dishwasher.nix
      ./ha-configs/roborock-charging.nix
    ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
 
  networking.hostName = "nixos"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = "Europe/Helsinki";

  # Select internationalisation properties.
  i18n.defaultLocale = "fi_FI.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "fi_FI.UTF-8";
    LC_IDENTIFICATION = "fi_FI.UTF-8";
    LC_MEASUREMENT = "fi_FI.UTF-8";
    LC_MONETARY = "fi_FI.UTF-8";
    LC_NAME = "fi_FI.UTF-8";
    LC_NUMERIC = "fi_FI.UTF-8";
    LC_PAPER = "fi_FI.UTF-8";
    LC_TELEPHONE = "fi_FI.UTF-8";
    LC_TIME = "fi_FI.UTF-8";
  };

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "fi";
    variant = "";
  };

  services.home-assistant = {
    enable = true;
    config = {
      homeassistant = {
        external_url = "http://192.168.101.156:8123";
        internal_url = "http://192.168.101.156:8123";
        auth_providers = [
          { type = "homeassistant"; }
          {
            type = "trusted_networks";
            trusted_networks = [ "192.168.101.0/24" "127.0.0.1" ];
            allow_bypass_login = false;
          }
        ];
      };
      http = {
        server_host = "0.0.0.0";
        trusted_proxies = [ "192.168.101.0/24" ];
        use_x_forwarded_for = true;
      };
      mobile_app = {};
    };
    extraComponents = [
      "hue"
      "google_translate"
      "miele"
      "lg_thinq"
      "roborock"
    ];
    customComponents = [
      (pkgs.buildHomeAssistantComponent rec {
        owner = "Jameshooper";
        domain = "tampere_sahko";
        version = "0.2.1";
        src = pkgs.fetchFromGitHub {
          inherit owner;
          repo = "tampere-sahko-ha";
          tag = "v${version}";
          hash = "sha256-HyzNM3VlQT2XksHwEHqwaXHJzGXvvbD7SnDQJbOVOrA=";
        };
      })
      (pkgs.buildHomeAssistantComponent rec {
        owner = "SurfHost";
        domain = "enablebanking";
        version = "0.8.0";
        src = pkgs.fetchFromGitHub {
          inherit owner;
          repo = "ha-enablebanking";
          tag = "v${version}";
          hash = "sha256-ZgteQVfzDxiAn7S0rxgBE8ss14pr3IaqEBkKSy4ME8I=";
        };
        patches = [ ./ha-configs/enablebanking-booked-balance.patch ];
      })
    ];
    extraPackages = python3Packages: with python3Packages; [
      aiousbwatcher
      serialx
    ];
    config = {
      automation = "!include /etc/nixos/ha-configs/automations.yml";
      wake_on_lan = {};

      switch = [
        {
	  platform = "wake_on_lan";
	  mac = "04:D9:F5:37:0B:DA";
	  name = "Olkkari PC";
	}
      ];
    };
  };

  services.verto-water.enable = true;

  # Allow access to Home Assistant from local network
  networking.firewall.allowedTCPPorts = [ 8123 ];

  # Configure console keymap
  console.keyMap = "fi";

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    # jack.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users."wote" = {
    linger = true;
    isNormalUser = true;
    description = "Wote";
    extraGroups = [ "networkmanager" "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPKnEgSnKJGY0XAzZGr1ETlnOeLeFr6CglbmduyLwK7m"
    ];
    packages = with pkgs; [
    #  thunderbird
    ];
  };

  # Install firefox.
  programs.firefox.enable = true;
  programs.git = {
    enable = true;
    config = {
      init.defaultBranch = "master";
      user = {
        name = "Valtteri Tarvus";
	email = "valtteri.tarvus@gmail.com";
      };
    };
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  environment.systemPackages = with pkgs; [
    neovim
    wget
    gh
    telegram-desktop
  ];

  services.logind.settings.Login = {
  	HandleLidSwitch = "ignore";
	HandleLidSwitchExternalPower = "ignore";
	HandleLidSwitchDocked = "ignore";
  };

  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowSuspendThenHibernation = "no";
    AllowHybridSleep = "no";
  };

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Prevent the BT service from restarting and dropping connections on rebuild
  systemd.services.bluetooth.unitConfig.X-RestartIfChanged = false;

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      AllowUsers = [ "wote" ];
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}
