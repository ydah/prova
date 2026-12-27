# frozen_string_literal: true

require "json"
require "rack/mock_request"

module Prova
  # Finds the source file and line behind a position in a bundle, such as one that esbuild writes.
  class SourceMap
    DIGITS = [*"A".."Z", *"a".."z", *"0".."9", "+", "/"].each_with_index.to_h.freeze

    def initialize(base_url, app)
      @base_url = base_url
      @app = Rack::MockRequest.new(app)
      @maps = Hash.new { |maps, path| maps[path] = load(path) }
    end

    def resolve(text)
      text.gsub(/#{Regexp.escape(@base_url)}([^\s():]+\.m?js):(\d+):(\d+)/) do |position|
        locate(Regexp.last_match(1), Regexp.last_match(2).to_i, Regexp.last_match(3).to_i) || position
      end
    end

    private

    def locate(path, line, column)
      sources, lines = @maps[path]
      _, source, source_line, source_column = lines&.at(line - 1)&.reverse_each&.find { |start,| start < column }
      "#{name(sources[source])}:#{source_line + 1}:#{source_column + 1}" if source
    rescue ArgumentError, TypeError
      # A source without a usable name, such as null.
      nil
    end

    # The paths in a map start at the folder of the bundle, which the URL does not tell.
    def name(source)
      file = File.expand_path(source, Rails.root.join("app/assets/builds"))
      File.exist?(file) ? file.delete_prefix("#{Rails.root}/") : source.sub(%r{\A(?:\.\.?/)+}, "")
    end

    def load(path)
      url = get(path)[/^\/\/# sourceMappingURL=(\S+)\s*\z/, 1]
      return unless url

      map = JSON.parse(url.start_with?("data:") ? url.split(",", 2).last.unpack1("m") : get(URI.join(@base_url + path, url).path))
      [map.fetch("sources"), decode(map.fetch("mappings"))]
    rescue StandardError
      # The position in the bundle is still of use.
      nil
    end

    def get(path) = @app.get(@base_url + path).body

    def decode(mappings)
      source = line = column = 0
      mappings.split(";").map do |group|
        start = 0
        group.split(",").filter_map do |segment|
          values = numbers(segment)
          start += values[0]
          next if values.size < 4

          [start, source += values[1], line += values[2], column += values[3]]
        end
      end
    end

    # Base64 digits of five bits each. The lowest bit of a number is its sign.
    def numbers(segment)
      value = shift = 0
      segment.each_char.with_object([]) do |char, values|
        digit = DIGITS.fetch(char)
        value |= (digit & 31) << shift
        next shift += 5 if digit > 31

        values << (value.odd? ? -(value >> 1) : value >> 1)
        value = shift = 0
      end
    end
  end
end
