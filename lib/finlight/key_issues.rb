# frozen_string_literal: true

module Finlight
  # The issue text for a keyword a method does not take, word for word as the server says it
  # (contract 3.2 for streams, 2.1 for search). Renamed keys name the Ruby keyword. Internal.
  module KeyIssues
    RENAMED = { language: "languages", exclude_empty_content: "has_content", source: "sources" }.freeze
    # The v2 switches (contract 2.1): `include` replaces them.
    V2_SWITCHES = %i[include_content include_entities include_events extended].freeze
    REST_ONLY = %i[from to order_by order limit cursor].freeze

    module_function

    # @param channel [Symbol] :search, :stream or :raw
    def issue(channel, key)
      key = key.to_s.to_sym
      return "renamed to #{RENAMED.fetch(key)}" if RENAMED.key?(key)
      return v2_switch_issue(channel) if V2_SWITCHES.include?(key)

      if channel != :search
        return "not available on a stream" if REST_ONLY.include?(key)
        return "set by the SDK; leave it out" if key == :payload_version
      end
      return "not available on raw: raw is delivered before tagging" if raw_filter_outside?(channel, key)

      "unknown field"
    end

    def v2_switch_issue(channel)
      channel == :raw ? "unknown field" : "use include with payloadVersion 3"
    end

    def raw_filter_outside?(channel, key)
      channel == :raw && ARTICLE_FILTER_KEYS.include?(key)
    end

    # @return [ValidationError]
    def error(method, channel, key)
      ValidationError.new(%(#{method} parameter "#{key}": #{issue(channel, key)}), param: key.to_s)
    end

    # The error for `include` on a raw stream, which names the values the caller passed.
    def raw_include_error(method, value)
      listed = value.is_a?(Array) ? value.join(", ") : value.to_s
      issue = listed.empty? ? "raw delivers the skeleton only" : "raw delivers the skeleton only: #{listed}"
      ValidationError.new(%(#{method} parameter "include": #{issue}), param: "include")
    end
  end

  private_constant :KeyIssues
end
