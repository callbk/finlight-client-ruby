# frozen_string_literal: true

module Finlight
  # The finlight API v3 client.
  #
  #   client = Finlight::Client.new(api_key: ENV.fetch("FINLIGHT_API_KEY"))
  #   page = client.articles.search(query: "ticker:NVDA", limit: 10)
  #
  # The client is safe to share between threads and can run several streams at once.
  class Client
    # @return [Config]
    attr_reader :config
    # @return [Articles]
    attr_reader :articles
    # @return [Companies]
    attr_reader :companies
    # @return [Sources]
    attr_reader :sources

    # @param config [Config, nil] a ready Config; or pass its keys as keywords (api_key: required)
    def initialize(config: nil, **options)
      if config
        raise ValidationError.new("pass either config: or keywords, not both", param: "config") unless options.empty?
        raise ValidationError.new("config must be a Finlight::Config", param: "config") unless config.is_a?(Config)

        @config = config
      else
        raise ValidationError.new("api_key must be a non-empty String", param: "api_key") unless options.key?(:api_key)

        @config = Config.new(**options)
      end
      http = HttpTransport.new(@config)
      @articles = Articles.new(http, @config)
      @companies = Companies.new(http, @config)
      @sources = Sources.new(http, @config)
      @streams = {}
      @mutex = Mutex.new
    end

    def inspect
      "#<Finlight::Client base_url=#{@config.base_url.inspect}>"
    end
    alias to_s inspect

    # Opens an enriched stream (`<wss_url>`). Nothing connects until you iterate it. It takes the
    # same filters as articles.search (Finlight::ARTICLE_FILTER_KEYS), plus `include`,
    # `include_updates` and `client_nonce`.
    #
    # Hooks: on_admitted(AdmittedInfo), on_reconnect(ReconnectInfo), on_error(Error),
    # on_quota_wait(QuotaWaitInfo). They run on the iterating thread.
    #
    # @param client_nonce [String, nil] sent on every connection of this stream; without it the SDK
    #   makes one per connection
    # @param takeover [Boolean] replace the stalest connection when your connection limit is reached
    # @return [Stream]
    def stream(query: nil, sources: nil, opt_in_sources: nil, exclude_sources: nil, source_types: nil,
               exclude_source_types: nil, languages: nil, tickers: nil, countries: nil, categories: nil,
               has_content: nil, roles: nil, min_relevance: nil, sectors: nil, company_countries: nil,
               exchanges: nil, event_types: nil, event_directions: nil, min_importance: nil, include: nil,
               include_updates: nil, client_nonce: nil, takeover: false, on_admitted: nil, on_reconnect: nil,
               on_error: nil, on_quota_wait: nil, **unknown)
      Params.reject_unknown!(unknown, "stream", :stream)
      frame = Params.subscribe_frame(
        { query: query, sources: sources, opt_in_sources: opt_in_sources, exclude_sources: exclude_sources,
          source_types: source_types, exclude_source_types: exclude_source_types, languages: languages,
          tickers: tickers, countries: countries, categories: categories, has_content: has_content, roles: roles,
          min_relevance: min_relevance, sectors: sectors, company_countries: company_countries,
          exchanges: exchanges, event_types: event_types, event_directions: event_directions,
          min_importance: min_importance, include: include, include_updates: include_updates,
          client_nonce: client_nonce },
        raw: false
      )
      open_stream(frame, false, takeover, on_admitted: on_admitted, on_reconnect: on_reconnect, on_error: on_error,
                                          on_quota_wait: on_quota_wait)
    end

    # Opens a raw stream (`<wss_url>/raw`): articles before enrichment, without content, sentiment,
    # companies or events. It takes the raw filters (Finlight::RAW_FILTER_KEYS), `include_updates`
    # and `client_nonce`, and no `include`.
    #
    # @return [Stream]
    def raw_stream(query: nil, sources: nil, exclude_sources: nil, source_types: nil, exclude_source_types: nil,
                   languages: nil, include_updates: nil, client_nonce: nil, takeover: false, on_admitted: nil,
                   on_reconnect: nil, on_error: nil, on_quota_wait: nil, **unknown)
      Params.reject_unknown!(unknown, "raw_stream", :raw)
      frame = Params.subscribe_frame(
        { query: query, sources: sources, exclude_sources: exclude_sources, source_types: source_types,
          exclude_source_types: exclude_source_types, languages: languages, include_updates: include_updates,
          client_nonce: client_nonce },
        raw: true
      )
      open_stream(frame, true, takeover, on_admitted: on_admitted, on_reconnect: on_reconnect, on_error: on_error,
                                         on_quota_wait: on_quota_wait)
    end
    # rubocop:enable Metrics/ParameterLists

    # Closes every stream this client opened that is still running.
    def close
      streams = @mutex.synchronize { @streams.keys }
      streams.each(&:close)
      nil
    end

    private

    def open_stream(frame, raw, takeover, **hooks)
      Params.bool!(takeover, "takeover")
      hooks.each do |name, hook|
        next if hook.nil? || hook.respond_to?(:call)

        raise ValidationError.new("#{name} must respond to call", param: name.to_s)
      end
      stream = Stream.new(@config, frame, raw: raw, takeover: takeover, hooks: hooks,
                                          on_close: ->(s) { @mutex.synchronize { @streams.delete(s) } })
      @mutex.synchronize { @streams[stream] = true }
      stream
    end
  end
end
