require "yast"
require "yast2/execute"

module Y2Country
  # Debian port: the languages of the system are the locales generated from
  # /etc/locale.gen by locale-gen (package locales); Debian has no language
  # packages to install and no /etc/sysconfig/language. The main language is
  # written by systemd-localed ("localectl set-locale"), which Debian stores in
  # /etc/default/locale; localed refuses a locale that is not generated.
  module DebianLocales
    LOCALE_GEN = "/etc/locale.gen".freeze
    SUPPORTED = "/usr/share/i18n/SUPPORTED".freeze

    class << self
      include Yast::Logger

      # Locale name of a YaST language code, as in /usr/share/i18n/SUPPORTED:
      # "de_CH" => "de_CH.UTF-8", "ca_ES@valencia" => "ca_ES.UTF-8@valencia"
      def locale_for(lang)
        code, modifier = lang.sub(/\.[^@]*/, "").split("@", 2)
        modifier ? "#{code}.UTF-8@#{modifier}" : "#{code}.UTF-8"
      end

      # YaST language code of a UTF-8 locale name (reverse of {locale_for})
      def lang_for(locale)
        locale.sub(/\.UTF-8/i, "")
      end

      # @return [Array<String>] YaST codes of the UTF-8 locales enabled in
      #   /etc/locale.gen
      def enabled(file = LOCALE_GEN)
        return [] unless ::File.exist?(file)

        ::File.readlines(file).each_with_object([]) do |line, langs|
          next unless line =~ /\A\s*(\S+)\s+UTF-8\s*\z/

          langs << lang_for(Regexp.last_match(1))
        end
      end

      # @return [Boolean] whether glibc can generate the locale of a language
      def supported?(lang)
        supported_locales.include?(locale_for(lang))
      end

      # Enables the locales of the given languages and disables the removed
      # ones in /etc/locale.gen, then runs locale-gen if anything changed.
      #
      # @param langs [Array<String>] languages to generate
      # @param removed [Array<String>] languages to stop generating
      # @return [Array<String>] languages glibc does not support (not written)
      def write(langs, removed: [], file: LOCALE_GEN)
        unsupported = langs.reject { |l| supported?(l) }
        wanted = (langs - unsupported).map { |l| locale_for(l) }
        unwanted = (removed - langs).map { |l| locale_for(l) }

        lines = ::File.exist?(file) ? ::File.readlines(file) : []
        changed = false
        wanted.each do |locale|
          entry = "#{locale} UTF-8"
          index = lines.index { |l| l =~ /\A#?\s*#{Regexp.escape(entry)}\s*\z/ }
          if index.nil?
            lines << "#{entry}\n"
            changed = true
          elsif lines[index].start_with?("#")
            lines[index] = "#{entry}\n"
            changed = true
          end
        end
        unwanted.each do |locale|
          lines.each_with_index do |line, index|
            next unless line =~ /\A\s*#{Regexp.escape(locale)}\s+UTF-8\s*\z/

            lines[index] = "# #{line.strip}\n"
            changed = true
          end
        end

        if changed
          log.info "locales: generate #{wanted}, remove #{unwanted}"
          ::File.write(file, lines.join)
          Yast::Execute.on_target!("locale-gen")
        end
        unsupported
      end

    private

      def supported_locales
        @supported_locales ||= if ::File.exist?(SUPPORTED)
          ::File.readlines(SUPPORTED).map { |l| l.split.first }.compact
        else
          []
        end
      end
    end
  end
end
