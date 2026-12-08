# frozen_string_literal: true

require "date"
require "json"

module Finlight
  # Shape checks and serialization of request parameters. Internal.
  #
  # The set of keys is fixed; values of vocabularies stay open (any String). Only the keys the
  # caller set are sent, with the exact wire name; nil means "not set".
  module Params
    module_function

    def fail!(message, param)
      raise ValidationError.new(message, param: param)
    end

    # Fails on the first keyword the method does not take. `channel` is :search, :stream or :raw.
    # On a raw stream `include` is caught first (any value but nil, also an empty list).
    def reject_unknown!(unknown, method, channel)
      return if unknown.nil? || unknown.empty?

      if channel == :raw
        include_entry = unknown.find { |k, _| k.to_s == "include" }
        raise KeyIssues.raw_include_error(method, include_entry[1]) if include_entry && !include_entry[1].nil?

        unknown = unknown.reject { |k, _| k.to_s == "include" }
      end
      key = unknown.keys.first
      raise KeyIssues.error(method, channel, key) if key
    end

    def string!(value, name, max: nil, non_empty: false)
      fail!("#{name} must be a String", name) unless value.is_a?(String)
      fail!("#{name} must not be empty", name) if non_empty && value.empty?
      fail!("#{name} must be at most #{max} characters", name) if max && value.length > max
      value
    end

    def strings!(value, name, non_empty: false)
      fail!("#{name} must be an Array of Strings", name) unless value.is_a?(Array) && value.all?(String)
      fail!("#{name} must not be empty", name) if non_empty && value.empty?
      value.map { |v| v.dup.freeze }.freeze
    end

    def bool!(value, name)
      fail!("#{name} must be true or false", name) unless [true, false].include?(value)
      value
    end

    def limit!(value, name = "limit")
      fail!("#{name} must be an Integer from 1 to 100", name) unless value.is_a?(Integer) && value.between?(1, 100)
      value
    end

    def relevance!(value, name)
      # Only Integer and Float go out as JSON numbers; Rational, BigDecimal, Complex do not.
      number = value.is_a?(Integer) || (value.is_a?(Float) && value.finite?)
      fail!("#{name} must be an Integer or Float from 0 to 1", name) unless number && value.between?(0, 1)
      value
    end

    # Returns the include list, or nil when empty (an empty include is left out).
    def include!(value, name = "include")
      list = strings!(value, name)
      fail!("#{name} takes at most 3 values", name) if list.size > 3
      list.empty? ? nil : list
    end

    # Date and time: a Time (or DateTime) goes out as UTC ISO 8601 with milliseconds and Z,
    # a Date as YYYY-MM-DD, a String unchanged.
    def time!(value, name)
      case value
      when String then value.dup.freeze
      when Time then TimeParse.format(value)
      when DateTime then TimeParse.format(value.to_time)
      when Date then value.strftime("%Y-%m-%d")
      else fail!("#{name} must be a Time, Date or String", name)
      end
    end

    def ids!(value, name = "ids")
      unless value.is_a?(Array) && value.all? { |v| v.is_a?(Integer) && v >= 1 } && value.size.between?(1, 10)
        fail!("#{name} must be an Array of 1 to 10 Integers >= 1", name)
      end
      value.dup.freeze
    end

    # Percent-encodes one query value or path segment (RFC 3986 unreserved characters stay).
    def escape(value)
      value.to_s.b.gsub(/[^A-Za-z0-9\-._~]/n) { |c| format("%%%02X", c.ord) }
    end

    def query_string(pairs)
      pairs.map { |k, v| "#{escape(k)}=#{escape(v)}" }.join("&")
    end

    # JSON text of a request body; {} for no parameters.
    def json(hash)
      JSON.generate(hash)
    end

    # Wire name of a keyword: its camelCase form.
    def wire_name(key)
      key.to_s.gsub(/_([a-z])/) { Regexp.last_match(1).upcase }
    end

    # How the value of each filter is checked; every filter that is not listed takes a list of strings.
    SPECIAL_KINDS = { query: :string, min_importance: :string, languages: :languages, has_content: :bool,
                      min_relevance: :relevance }.freeze
    # One table for every channel: the shared filter list decides, the channel tables derive from it.
    FILTER_KINDS = ARTICLE_FILTER_KEYS.to_h { |key| [key, SPECIAL_KINDS.fetch(key, :strings)] }.freeze
    FILTER_WIRE = ARTICLE_FILTER_KEYS.to_h { |key| [key, wire_name(key)] }.freeze

    SEARCH_KEYS = FILTER_WIRE.merge(
      %i[from to order_by order limit cursor include].to_h { |key| [key, wire_name(key)] }
    ).freeze
    STREAM_KEYS = FILTER_WIRE.merge(
      %i[include include_updates client_nonce].to_h { |key| [key, wire_name(key)] }
    ).freeze
    RAW_STREAM_KEYS = FILTER_WIRE.slice(*RAW_FILTER_KEYS).merge(
      %i[include_updates client_nonce].to_h { |key| [key, wire_name(key)] }
    ).freeze

    def filter_value(key, value, name)
      case FILTER_KINDS.fetch(key)
      when :strings then strings!(value, name)
      when :string then string!(value, name)
      when :languages then strings!(value, name, non_empty: true)
      when :bool then bool!(value, name)
      when :relevance then relevance!(value, name)
      end
    end

    # Body of POST /v3/articles/search from the keywords the caller set.
    def search_body(args)
      body = {}
      args.each do |key, value|
        next if value.nil?

        wire = SEARCH_KEYS.fetch(key)
        body[wire] = search_value(key, value, key.to_s)
        body.delete(wire) if body[wire].nil?
      end
      body
    end

    def search_value(key, value, name)
      return filter_value(key, value, name) if FILTER_KINDS.key?(key)

      case key
      when :from, :to then time!(value, name)
      when :order_by, :order, :cursor then string!(value, name)
      when :limit then limit!(value, name)
      when :include then include!(value, name)
      end
    end

    # Subscribe frame, built from the fixed key table of the channel (never a copy of the caller's
    # object). Keys the channel does not take fail with the contract text.
    def subscribe_frame(args, raw:)
      table = raw ? RAW_STREAM_KEYS : STREAM_KEYS
      channel = raw ? :raw : :stream
      method = raw ? "raw_stream" : "stream"
      args.each { |key, value| raise KeyIssues.error(method, channel, key) unless value.nil? || table.key?(key) }
      frame = { "payloadVersion" => PAYLOAD_VERSION }
      table.each do |key, wire|
        value = args[key]
        next if value.nil?

        checked = stream_value(key, value, key.to_s)
        frame[wire] = checked unless checked.nil?
      end
      frame.freeze
    end

    def stream_value(key, value, name)
      return filter_value(key, value, name) if FILTER_KINDS.key?(key)

      case key
      when :include then include!(value, name)
      when :include_updates then bool!(value, name)
      when :client_nonce then string!(value, name, non_empty: true)
      end
    end
  end

  # Internal: not part of the public API (only the sdk-style name table is), may change in any release.
  private_constant :Params
end
