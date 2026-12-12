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
    # its table "locale => default layout" is the one of the Debian installer
    KEYBOARD_CONFIG = "/var/lib/dpkg/info/keyboard-configuration.config".freeze

    # YaST codes whose XKB name does not follow "layout[-variant]"
    XKB_NAMES = {
      "ua-utf"       => ["ua", ""],
      "khmer"        => ["kh", ""],
      "tj_alt-UTF8"  => ["tj", ""],
      "arabic"       => ["ara", ""],
      # the default Finnish XKB layout is the former "kotoistus" variant
      "fi-kotoistus" => ["fi", ""]
    }.freeze

    # Layouts without Latin letters: a "us" layout is put first, with Alt+Shift to
    # switch, as the Debian installer does (user names, passwords); same list as
    # the keyboard-configuration package (and its kbdcompiler)
    NON_LATIN = ["af", "am", "ara", "ben", "bd", "bg", "bt", "by", "et", "ge", "gh", "gr",
                 "guj", "guru", "il", "in", "iq", "ir", "iku", "kan", "kh", "kz", "la", "lao",
                 "lk", "kg", "ma", "mk", "mm", "mn", "mv", "mal", "np", "ori", "pk", "ru",
                 "scc", "sy", "syr", "tel", "th", "tj", "tam", "tib", "ua", "ug", "uz"].freeze
    SWITCH_OPTION = "grp:alt_shift_toggle".freeze

    class << self
      include Yast::Logger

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
          # us first, as the Debian installer writes it ("us,ru")
          layout = "us,#{layout}"
          variant = ",#{variant}"
          options << SWITCH_OPTION
        end
        { layout: layout, model: model, variant: variant, options: options.join(",") }
      end

      # Every XKB layout and variant that the YaST list does not have, as
      # keyboard descriptions like the ones of {Keyboards.all_keyboards}: code
      # "layout" or "layout-variant" (alias: the same), name from XKB,
      # translated with the xkeyboard-config messages when available
      #
      # @param known [Array<Hash>] the YaST keyboard descriptions
      # @return [Array<Hash{String => String}>]
      def extra_keyboards(known)
        covered = known.map { |k| xkb_for(k["code"]) }.compact
        aliases = known.map { |k| k["alias"] }
        load_list
        pairs = layouts.map { |l| [l, ""] } +
          @variant_order.map { |layout, variant| [layout, variant] }
        (pairs - covered).map do |layout, variant|
          code = variant.empty? ? layout : "#{layout}-#{variant}"
          name = variant.empty? ? @descriptions[layout] : @descriptions["#{layout}(#{variant})"]
          {
            "description" => translate(name || code),
            "alias"       => aliases.include?(code) ? "xkb-#{code}" : code,
            "code"        => code
          }
        end
      end

      # Default XKB layout of a locale, as the Debian installer and
      # "dpkg-reconfigure keyboard-configuration" choose it ("fr_BE" => "be"),
      # from the table of the keyboard-configuration package
      #
      # @param lang [String] language code, e.g. "fr_BE"
      # @return [Array(String, String), nil] XKBLAYOUT and XKBVARIANT
      #   ("us,ru" and "," for Russian), nil without the table
      def layout_for_locale(lang)
        entry = locale_table.find do |patterns, _|
          patterns.any? { |p| ::File.fnmatch(p, lang) }
        end
        entry && entry.last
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
        @locale_table = nil
      end

      XKB_DOMAIN = "xkeyboard-config".freeze
      XKB_LOCALE_DIR = "/usr/share/locale".freeze

      # XKB names in the language of YaST, from the messages of xkb-data
      def translate(text)
        return text unless defined?(FastGettext) && ::File.directory?(XKB_LOCALE_DIR)

        unless FastGettext.translation_repositories.key?(XKB_DOMAIN)
          FastGettext.add_text_domain(XKB_DOMAIN, path: XKB_LOCALE_DIR, type: :mo)
        end
        FastGettext.with_domain(XKB_DOMAIN) { FastGettext._(text) }
      rescue StandardError => e
        log.warn "no translation of #{text}: #{e.message}"
        text
      end

    private

      # The "case $locale in" of keyboard-configuration.config, in order:
      # [[patterns], [layout, variant]]
      def locale_table
        return @locale_table if @locale_table

        @locale_table = []
        return @locale_table unless ::File.exist?(KEYBOARD_CONFIG)

        inside = false
        ::File.foreach(KEYBOARD_CONFIG) do |line|
          if !inside
            inside = line.start_with?('case "$locale" in')
            next
          end
          break if line =~ /\Aesac/

          code = line.sub(/#.*/, "").strip
          if code =~ /\A([^\s=]+)\)\z/
            patterns = Regexp.last_match(1).split("|").map { |p| p.delete("\\") }
            @locale_table << [patterns, ["", ""]]
          elsif (entry = @locale_table.last) && code =~ /\AXKB(LAYOUT|VARIANT)=(\S*)\z/
            entry.last[Regexp.last_match(1) == "LAYOUT" ? 0 : 1] = Regexp.last_match(2)
          end
        end
        @locale_table
      end

      def load_list
        return if @layouts

        @layouts = []
        @variants = Hash.new { |h, k| h[k] = [] }
        @variant_order = []
        @descriptions = {}
        return unless ::File.exist?(XKB_LIST)

        section = nil
        ::File.foreach(XKB_LIST) do |line|
          if line.start_with?("!")
            section = line[1..-1].strip
          elsif section == "layout" && line =~ /\A\s+(\S+)\s+(.*\S)/
            @layouts << Regexp.last_match(1)
            @descriptions[Regexp.last_match(1)] = Regexp.last_match(2)
          elsif section == "variant" && line =~ /\A\s+(\S+)\s+(\S+):\s*(.*\S)/
            variant, layout, name = Regexp.last_match.captures
            @variants[layout] << variant
            @variant_order << [layout, variant]
            @descriptions["#{layout}(#{variant})"] = name
          end
        end
      end
    end
  end
end
