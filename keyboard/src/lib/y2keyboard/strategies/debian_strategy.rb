require "yast"
require "yast2/execute"
require "y2keyboard/debian_xkb"
require "y2keyboard/keyboards"

module Y2Keyboard
  module Strategies
    # Debian port: keyboard layout of the running system, the Debian way
    #
    # - written with "localectl --no-convert set-x11-keymap": Debian's
    #   systemd-localed stores it in /etc/default/keyboard (keyboard-configuration);
    #   --no-convert: no /etc/vconsole.conf, which Debian does not use;
    # - applied to the text console by console-setup (keyboard-setup.service,
    #   as at boot); graphical sessions read it from localed.
    class DebianStrategy
      include Yast::Logger

      # @return [Array<String>] YaST keyboard codes known to XKB
      def codes
        Keyboards.all_keyboards.map { |k| k["code"] }.select { |c| DebianXkb.xkb_for(c) }
      end

      def apply_layout(keyboard_code)
        if keyboard_code.nil? || keyboard_code.empty?
          log.info "Keyboard has not been defined. Do not set it."
          return
        end

        settings = DebianXkb.settings_for(keyboard_code)
        if settings.nil?
          log.error "Keyboard #{keyboard_code} unknown to XKB, not set"
          return
        end

        log.info "Keyboard #{keyboard_code}: #{settings}"
        Yast::Execute.on_target!("localectl", "--no-convert", "set-x11-keymap",
          settings[:layout], settings[:model], settings[:variant], settings[:options])
        apply_to_console
      end

      def current_layout
        settings = DebianXkb.read_settings
        DebianXkb.code_for(settings["XKBLAYOUT"], settings["XKBVARIANT"], codes) || ""
      end

    private

      def apply_to_console
        Yast::Execute.on_target!("systemctl", "restart", "keyboard-setup.service")
      rescue Cheetah::ExecutionFailed => e
        # not fatal: the setting is saved and used at the next boot
        log.warn "console keyboard not reloaded: #{e.message} #{e.stderr}"
      end
    end
  end
end
