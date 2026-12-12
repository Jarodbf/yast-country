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
    #   as at boot); running X servers take it from udev, after
    #   "udevadm trigger --subsystem-match=input --action=change" (keyboard(5)),
    #   and from setxkbmap, as the Debian installer applies it.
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
        apply_to_x(settings)
      end

      def current_layout
        settings = DebianXkb.read_settings
        DebianXkb.code_for(settings["XKBLAYOUT"], settings["XKBVARIANT"], codes) || ""
      end

    private

      X_SOCKETS = "/tmp/.X11-unix/X*".freeze
      SETXKBMAP = "/usr/bin/setxkbmap".freeze

      # Running X servers: udev gives them the new layout, but an empty
      # variant or options are not in udev (an empty value is no property) and
      # Xorg keeps the old ones ("ch(fr)" after switching to "be"). So the full
      # layout is also set with setxkbmap on each display, as the Debian
      # installer does ("setxkbmap -option '' -model ..."), with the
      # authorization file of the X server.
      def apply_to_x(settings)
        return unless ::File.executable?(SETXKBMAP)

        auths = x_authorities
        Dir[X_SOCKETS].each do |socket|
          display = ":#{::File.basename(socket).delete_prefix("X")}"
          auths.find { |auth| setxkbmap(settings, display, auth) }
        end
      end

      # @return [Boolean] whether setxkbmap could talk to the display
      def setxkbmap(settings, display, auth)
        Yast::Execute.on_target!(SETXKBMAP, "-option", "", "-model", settings[:model],
          "-layout", settings[:layout], "-variant", settings[:variant],
          "-option", settings[:options], env: { "DISPLAY" => display, "XAUTHORITY" => auth })
        log.info "keyboard set on X display #{display}"
        true
      rescue Cheetah::ExecutionFailed => e
        log.info "X display #{display} not set with #{auth}: #{e.stderr}"
        false
      end

      # @return [Array<String>] the "-auth" files of the running X servers
      def x_authorities
        Dir["/proc/[0-9]*/cmdline"].each_with_object([]) do |file, auths|
          args = ::File.read(file).split("\0")
          next unless ["Xorg", "X"].include?(::File.basename(args.first.to_s))

          index = args.index("-auth")
          auths << args[index + 1] if index && args[index + 1]
        rescue SystemCallError
          next
        end.uniq
      end

      def apply_to_console
        [
          ["systemctl", "restart", "keyboard-setup.service"],
          # X servers read the layout from udev (64-xorg-xkb.rules imports
          # /etc/default/keyboard): re-sent to the running sessions, as the
          # Debian manual page keyboard(5) says
          ["udevadm", "trigger", "--subsystem-match=input", "--action=change"]
        ].each do |command|
          Yast::Execute.on_target!(*command)
        rescue Cheetah::ExecutionFailed => e
          # not fatal: the setting is saved and used at the next boot
          log.warn "keyboard not reloaded (#{command.first}): #{e.message} #{e.stderr}"
        end
      end
    end
  end
end
