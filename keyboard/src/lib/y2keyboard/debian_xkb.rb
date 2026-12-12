require "yast"

module Y2Keyboard
  # Debian port: on Debian the keyboard is described by XKB names in
  # /etc/default/keyboard (package keyboard-configuration), for the graphical
  # session and, through console-setup, for the text console. There are no
  # console keymaps (localectl list-keymaps fails), so the YaST codes, which are
  # named after XKB ("layout" or "layout-variant"), are converted to XKB.
  module DebianXkb
    KEYBOARD_FILE = "/etc/default/keyboard".freeze
    XKB_LIST = "/usr/share/X11/xkb/rules/evdev.lst".freeze
    DEFAULT_MODEL = "pc105".freeze

    # YaST codes whose XKB name does not follow "layout[-variant]"
    XKB_NAMES = {
      "ua-utf"       => ["ua", ""],
      "khmer"        => ["kh", ""],
      "tj_alt-UTF8"  => ["tj", ""],
      "arabic"       => ["ara", ""],
      # the default Finnish XKB layout is the former "kotoistus" variant
      "fi-kotoistus" => ["fi", ""]
    }.freeze

    # Layouts without Latin letters: a "us" layout is added after them, with
    # Alt+Shift to switch, as the Debian installer does (user names, passwords)
    NON_LATIN = ["ara", "gr", "ir", "kh", "ru", "tj", "ua"].freeze
    SWITCH_OPTION = "grp:alt_shift_toggle".freeze

    class << self
      # @return [Array(String, String), nil] XKB layout and variant of a YaST
      #   code, nil if XKB does not know it
      def xkb_for(code)
        return nil if code.nil? || code.empty?

        layout, variant = XKB_NAMES[code] || code.split("-", 2)
        variant ||= ""
        return nil unless layouts.include?(layout)
        return nil unless variant.empty? || variants.fetch(layout, []).include?(variant)

        [layout, variant]
      end

      # @return [String, nil] YaST code of an XKB setting (the first layout that
      #   is not the "us" fallback), nil if none matches
      def code_for(layout_list, variant_list, codes)
        layouts = layout_list.to_s.split(",", -1)
        variants = variant_list.to_s.split(",", -1)
        index = (layouts.size > 1 && layouts.first == "us") ? 1 : 0
        layout = layouts[index].to_s
        variant = variants[index].to_s
        return nil if layout.empty?

        codes.find { |c| xkb_for(c) == [layout, variant] } ||
          codes.find { |c| xkb_for(c) == [layout, ""] }
      end

      # @return [Hash{String => String}] the XKB* values of /etc/default/keyboard
      def read_settings(file = KEYBOARD_FILE)
        return {} unless ::File.exist?(file)

        ::File.readlines(file).each_with_object({}) do |line, settings|
          next unless line =~ /\A\s*(XKB\w+)\s*=\s*"?([^"\n]*)"?\s*\z/

          settings[Regexp.last_match(1)] = Regexp.last_match(2)
        end
      end

      # XKB values to write for a YaST code, keeping the model and the options
      #
      # @return [Hash{Symbol => String}, nil] :layout, :model, :variant, :options
      def settings_for(code, current = read_settings)
        layout, variant = xkb_for(code)
        return nil unless layout

        model = current["XKBMODEL"].to_s
        model = DEFAULT_MODEL if model.empty?
        options = current["XKBOPTIONS"].to_s.split(",").reject { |o| o.start_with?("grp:") }
        if NON_LATIN.include?(layout)
          layout = "#{layout},us"
          variant = "#{variant},"
          options << SWITCH_OPTION
        end
        { layout: layout, model: model, variant: variant, options: options.join(",") }
      end

      # @return [Array<String>] XKB layouts
      def layouts
        load_list
        @layouts
      end

      # @return [Hash{String => Array<String>}] XKB variants by layout
      def variants
        load_list
        @variants
      end

      # forget the parsed XKB list (tests)
      def reset
        @layouts = nil
        @variants = nil
      end

    private

      def load_list
        return if @layouts

        @layouts = []
        @variants = Hash.new { |h, k| h[k] = [] }
        return unless ::File.exist?(XKB_LIST)

        section = nil
        ::File.foreach(XKB_LIST) do |line|
          if line.start_with?("!")
            section = line[1..-1].strip
          elsif section == "layout" && line =~ /\A\s+(\S+)\s/
            @layouts << Regexp.last_match(1)
          elsif section == "variant" && line =~ /\A\s+(\S+)\s+(\S+):/
            @variants[Regexp.last_match(2)] << Regexp.last_match(1)
          end
        end
      end
    end
  end
end
