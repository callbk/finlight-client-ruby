# frozen_string_literal: true

# One filter set for search, stream and raw stream, the per-stream eventId dedupe and the frame
# metadata (contract 2.2, 3.2, 3.3 and 5). Mocks and kit fixtures only, no network.
RSpec.describe "channel parity" do
  # The lists of contract 2.2 and 3.2, written out by hand (not derived from the SDK).
  contract_filters = %w[query sources optInSources excludeSources sourceTypes excludeSourceTypes languages tickers
                        countries categories hasContent roles minRelevance sectors companyCountries exchanges
                        eventTypes eventDirections minImportance]
  contract_raw_filters = %w[query sources excludeSources sourceTypes excludeSourceTypes languages]

  let(:server) { WsServer.new }
  let(:clock) { FakeClock.new }
  let(:article) { Kit.load("fixtures/decode/full-article.json")["wire"] }
  let(:admitted_frame) do
    { "event" => "connection.admitted", "payloadVersion" => 3,
      "data" => { "leaseId" => "l", "serverNow" => 1, "clientNonce" => "n" } }
  end

  after do
    server.close
    wait_until("background threads to end") { finlight_threads.empty? }
  end

  def client(**options)
    Finlight::Client.new(api_key: Kit::KEY, wss_url: server.url, clock: clock, **options)
  end

  def camel(key)
    key.to_s.gsub(/_([a-z])/) { Regexp.last_match(1).upcase }
  end

  def article_frame(event_id, event: "article.created", id: article["id"], **extra)
    { "eventId" => event_id, "event" => event, "occurredAt" => "2026-11-23T21:00:30.000Z", "payloadVersion" => 3,
      "data" => article.merge("id" => id) }.merge(extra.transform_keys(&:to_s))
  end

  def consume(stream)
    items = Thread::Queue.new
    thread = Thread.new do
      stream.each { |event| items << event }
      nil
    rescue StandardError => e
      e
    end
    [items, thread]
  end

  def keyword_names(klass, method)
    klass.instance_method(method).parameters.filter_map { |kind, name| name if kind == :key }
  end

  describe "the filter lists" do
    it "ARTICLE_FILTER_KEYS and RAW_FILTER_KEYS are the lists of the contract, in kit order" do
      expect(Finlight::ARTICLE_FILTER_KEYS.map { |k| camel(k) }).to eq(contract_filters)
      expect(Finlight::RAW_FILTER_KEYS.map { |k| camel(k) }).to eq(contract_raw_filters)
      expect(Finlight::ARTICLE_FILTER_KEYS).to all(be_a(Symbol))
      expect(Finlight::ARTICLE_FILTER_KEYS).to be_frozen
    end

    it "derives the key tables from the lists" do
      params = FinlightInternal::Params
      filters = Finlight::ARTICLE_FILTER_KEYS
      expect(params::FILTER_KINDS.keys).to eq(filters)
      expect(params::SEARCH_KEYS.keys).to eq(filters + %i[from to order_by order limit cursor include])
      expect(params::STREAM_KEYS.keys).to eq(filters + %i[include include_updates client_nonce])
      expect(params::RAW_STREAM_KEYS.keys).to eq(Finlight::RAW_FILTER_KEYS + %i[include_updates client_nonce])
      expect(params::SEARCH_KEYS.values).to eq(contract_filters + %w[from to orderBy order limit cursor include])
      expect(params::STREAM_KEYS.values).to eq(contract_filters + %w[include includeUpdates clientNonce])
      expect(params::RAW_STREAM_KEYS.values).to eq(contract_raw_filters + %w[includeUpdates clientNonce])
    end

    it "the public methods take exactly these keywords (search and stream: 19 filters, raw: the subset)" do
      filters = Finlight::ARTICLE_FILTER_KEYS
      hooks = %i[takeover on_admitted on_reconnect on_error on_quota_wait]
      expect(keyword_names(Finlight::Articles, :search)).to match_array(filters + %i[from to order_by order limit cursor
                                                                                     include])
      expect(keyword_names(Finlight::Articles, :search_all))
        .to match_array(filters + %i[from to order_by order limit cursor include max_pages])
      expect(keyword_names(Finlight::Client, :stream) - hooks)
        .to match_array(filters + %i[include include_updates client_nonce])
      expect(keyword_names(Finlight::Client, :raw_stream) - hooks)
        .to match_array(Finlight::RAW_FILTER_KEYS + %i[include_updates client_nonce])
    end
  end

  describe "local key errors (Review Focus 4, contract 3.2 and 2.1 texts)" do
    # key, search, stream, raw (nil = valid on that channel). The issue is the contract text; the
    # renamed hints name the Ruby keyword.
    v2 = "use include with payloadVersion 3"
    raw_issue = "not available on raw: raw is delivered before tagging"
    rows = [
      [:language, "renamed to languages", "renamed to languages", "renamed to languages"],
      [:exclude_empty_content, "renamed to has_content", "renamed to has_content", "renamed to has_content"],
      [:source, "renamed to sources", "renamed to sources", "renamed to sources"],
      [:include_content, v2, v2, "unknown field"],
      [:include_entities, v2, v2, "unknown field"],
      [:include_events, v2, v2, "unknown field"],
      [:extended, v2, v2, "unknown field"],
      [:from, nil, "not available on a stream", "not available on a stream"],
      [:to, nil, "not available on a stream", "not available on a stream"],
      [:order_by, nil, "not available on a stream", "not available on a stream"],
      [:order, nil, "not available on a stream", "not available on a stream"],
      [:limit, nil, "not available on a stream", "not available on a stream"],
      [:cursor, nil, "not available on a stream", "not available on a stream"],
      [:payload_version, "unknown field", "set by the SDK; leave it out", "set by the SDK; leave it out"],
      [:opt_in_sources, nil, nil, raw_issue],
      [:tickers, nil, nil, raw_issue],
      [:countries, nil, nil, raw_issue],
      [:categories, nil, nil, raw_issue],
      [:has_content, nil, nil, raw_issue],
      [:roles, nil, nil, raw_issue],
      [:min_relevance, nil, nil, raw_issue],
      [:sectors, nil, nil, raw_issue],
      [:company_countries, nil, nil, raw_issue],
      [:exchanges, nil, nil, raw_issue],
      [:event_types, nil, nil, raw_issue],
      [:event_directions, nil, nil, raw_issue],
      [:min_importance, nil, nil, raw_issue],
      [:bogus, "unknown field", "unknown field", "unknown field"]
    ]
    dials = []
    let(:counting_client) do
      dials.clear
      refuse = lambda do |*|
        dials << 1
        raise "no dial expected"
      end
      Finlight::Client.new(api_key: Kit::KEY, base_url: mock_http.url, clock: recording_clock, ws_connect: refuse)
    end

    rows.each do |key, search, stream, raw|
      { "articles.search" => search, "stream" => stream, "raw_stream" => raw }.each do |method, issue|
        next if issue.nil?

        it "#{method}(#{key}: ...) says #{issue.inspect}" do
          call = lambda do
            case method
            when "articles.search" then counting_client.articles.search(key => ["x"])
            when "stream" then counting_client.stream(key => ["x"])
            else counting_client.raw_stream(key => ["x"])
            end
          end
          expect(&call).to raise_error(Finlight::ValidationError) { |e|
            expect(e.message).to eq(%(#{method} parameter "#{key}": #{issue}))
            expect(e.param).to eq(key.to_s)
          }
          expect(dials).to eq([])
          expect(mock_http.requests).to eq([])
        end
      end
    end

    it "articles.search_all names its own method" do
      expect { counting_client.articles.search_all(language: "en") }
        .to raise_error(Finlight::ValidationError, 'articles.search_all parameter "language": renamed to languages')
    end

    it "raw_stream include names the values, with or without any (before the key check, also include: [])" do
      expect { counting_client.raw_stream(include: %w[content events]) }
        .to raise_error(Finlight::ValidationError, 'raw_stream parameter "include": raw delivers the skeleton only: ' \
                                                   "content, events")
      expect { counting_client.raw_stream(include: []) }
        .to raise_error(Finlight::ValidationError, 'raw_stream parameter "include": raw delivers the skeleton only')
      expect { counting_client.raw_stream(roles: ["x"], include: ["content"]) }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("include") }
      expect(dials).to eq([])
    end

    it "keeps raising a rescuable ValidationError (an ArgumentError) as in 1.0.0" do
      expect { counting_client.stream(language: "en") }.to raise_error(ArgumentError)
    end

    it "a nil include on raw means not set (nothing raised)" do
      raw = client.raw_stream(include: nil)
      expect(raw).to be_a(Finlight::Stream)
    end

    it "checks the values search checks, on streams too (languages: [], min_relevance outside 0 to 1)" do
      expect { counting_client.stream(languages: []) }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("languages") }
      expect { counting_client.raw_stream(languages: []) }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("languages") }
      expect { counting_client.stream(min_relevance: 1.5) }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("min_relevance") }
      expect { counting_client.stream(has_content: "yes") }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("has_content") }
      expect { counting_client.stream(client_nonce: "") }
        .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("client_nonce") }
      expect(dials).to eq([])
    end
  end

  describe "the subscribe frame (Review Focus 5, contract 5)" do
    def subscribe_of(stream)
      _items, thread = consume(stream)
      conn = server.next_connection
      frame = conn.recv
      stream.close
      thread.join(3)
      frame
    end

    it "sends false, 0 and empty lists as set, and leaves out what is not set" do
      frame = subscribe_of(client.stream(query: "q", has_content: false, tickers: [], sources: [], roles: [],
                                         min_relevance: 0, client_nonce: "c-fixed"))
      expect(frame).to eq({ "payloadVersion" => 3, "query" => "q", "hasContent" => false, "tickers" => [],
                            "sources" => [], "roles" => [], "minRelevance" => 0, "clientNonce" => "c-fixed" })
    end

    it "raw: empty lists as set, nothing else" do
      frame = subscribe_of(client.raw_stream(sources: [], exclude_source_types: [], client_nonce: "c-fixed"))
      expect(frame).to eq({ "payloadVersion" => 3, "sources" => [], "excludeSourceTypes" => [],
                            "clientNonce" => "c-fixed" })
    end

    it "without parameters only payloadVersion and the nonce" do
      expect(subscribe_of(client.stream).keys.sort).to eq(%w[clientNonce payloadVersion])
      expect(subscribe_of(client.raw_stream).keys.sort).to eq(%w[clientNonce payloadVersion])
    end

    it "nil means not set" do
      frame = subscribe_of(client.stream(query: nil, has_content: nil, languages: nil, include: nil,
                                         client_nonce: nil))
      expect(frame.keys.sort).to eq(%w[clientNonce payloadVersion])
    end

    it "all 19 filters reach the stream frame, the 6 raw filters the raw frame" do
      values = {
        query: "ticker:NVDA", has_content: true, min_relevance: 0.5, min_importance: "high"
      }
      Finlight::ARTICLE_FILTER_KEYS.each { |k| values[k] ||= ["v-#{k}"] }
      frame = subscribe_of(client.stream(**values, include: ["companies"], include_updates: false, client_nonce: "c-1"))
      expected = values.to_h { |k, v| [camel(k), v] }
      expect(frame).to eq(expected.merge("payloadVersion" => 3, "include" => ["companies"],
                                         "includeUpdates" => false, "clientNonce" => "c-1"))
      expect(frame.keys.size).to eq(19 + 4)

      raw_values = values.slice(*Finlight::RAW_FILTER_KEYS)
      frame = subscribe_of(client.raw_stream(**raw_values, include_updates: true, client_nonce: "c-2"))
      expect(frame).to eq(raw_values.to_h { |k, v| [camel(k), v] }
                                    .merge("payloadVersion" => 3, "includeUpdates" => true, "clientNonce" => "c-2"))
    end

    it "sends a set client_nonce on every connection, also after a reconnect" do
      stream = client.stream(query: "x", client_nonce: "c-fixed")
      _items, thread = consume(stream)
      conn = server.next_connection
      expect(conn.recv["clientNonce"]).to eq("c-fixed")
      conn.close(1001)
      wait_until("the redial wait") { clock.next_deadline }
      clock.advance(clock.next_deadline - clock.now)
      expect(server.next_connection.recv["clientNonce"]).to eq("c-fixed")
      stream.close
      thread.join(3)
    end

    it "makes one nonce per connection when none is set" do
      stream = client.stream(query: "x")
      _items, thread = consume(stream)
      conn = server.next_connection
      first = conn.recv["clientNonce"]
      conn.close(1001)
      wait_until("the redial wait") { clock.next_deadline }
      clock.advance(clock.next_deadline - clock.now)
      second = server.next_connection.recv["clientNonce"]
      expect(first).to start_with("c-")
      expect(second).to start_with("c-")
      expect(second).not_to eq(first)
      stream.close
      thread.join(3)
    end
  end

  describe "frame metadata" do
    it "reaches the StreamEvent next to the existing members" do
      stream = client.stream(query: "x")
      items, thread = consume(stream)
      conn = server.next_connection
      conn.recv
      conn.send_frame(admitted_frame)
      conn.send_frame(article_frame("evt_1", event: "article.updated", changedFields: %w[title summary]))
      event = items.pop(timeout: 3)
      expect(event.event_id).to eq("evt_1")
      expect(event.occurred_at).to eq("2026-11-23T21:00:30.000Z")
      expect(event.payload_version).to eq(3)
      expect(event.changed_fields).to eq(%w[title summary])
      expect([event.kind, event.event, event.data.id]).to eq(["updated", "article.updated", article["id"]])
      stream.close
      thread.join(3)
    end

    it "is nil where the frame has no such key or the type does not fit, and delivers the frame" do
      stream = client.stream(query: "x")
      items, thread = consume(stream)
      conn = server.next_connection
      conn.recv
      conn.send_frame(admitted_frame)
      conn.send_frame({ "event" => "article.created", "data" => article })
      conn.send_frame({ "event" => "article.created", "data" => article })
      conn.send_frame(article_frame(12, occurredAt: 5, changedFields: "title", payloadVersion: "3"))
      events = Array.new(3) { items.pop(timeout: 3) }
      events.each do |event|
        expect([event.event_id, event.occurred_at, event.payload_version, event.changed_fields]).to eq([nil] * 4)
      end
      stream.close
      thread.join(3)
    end

    it "keeps an empty eventId as it came" do
      frame = FinlightInternal::Frames.decode(JSON.generate(article_frame("")))
      expect(frame.fields[:event_id]).to eq("")
    end

    it "keeps a StreamEvent built the 1.0.0 way equal in shape (kind, event, data)" do
      event = Finlight::StreamEvent.new(kind: "created", event: "article.created", data: nil)
      expect(event.to_h).to eq({ kind: "created", event: "article.created", data: nil })
      expect(event.event_id).to be_nil
      expect(Finlight::StreamEvent.members).to eq(%i[kind event data])
    end
  end

  describe "dedupe by eventId" do
    let(:session) { Struct.new(:working, :last_pong, :admitted).new }

    def stream_for(**config)
      cfg = Finlight::Config.new(api_key: Kit::KEY, **config)
      Finlight::Stream.new(cfg, { "payloadVersion" => 3 }, raw: false, takeover: false, hooks: {})
    end

    def feed(stream, frame)
      stream.handle_frame(session, FinlightInternal::Frames.decode(JSON.generate(frame)))
    end

    def delivered(stream)
      queue = stream.instance_variable_get(:@queue)
      out = []
      out << queue.pop until queue.empty?
      out.filter_map { |kind, event| event if kind == :item }
    end

    it "exposes the cap as a named constant and uses it as the default (Review Focus 3)" do
      expect(Finlight::DEDUPE_CACHE_SIZE).to eq(10_000)
      expect(Finlight::Config.new(api_key: "k").dedupe_cache_size).to eq(10_000)
    end

    it "forgets the oldest eventId after the cap plus one frames, FIFO (Review Focus 3)" do
      stream = stream_for
      (1..10_001).each { |n| feed(stream, article_frame("evt_#{n}")) }
      expect(delivered(stream).size).to eq(10_001)
      feed(stream, article_frame("evt_2"))
      feed(stream, article_frame("evt_10001"))
      expect(delivered(stream)).to eq([]) # still remembered
      feed(stream, article_frame("evt_1"))
      expect(delivered(stream).map(&:event_id)).to eq(["evt_1"]) # evicted as the oldest
    end

    it "does not refresh a remembered id on a hit (FIFO, not LRU)" do
      stream = stream_for(dedupe_cache_size: 2)
      feed(stream, article_frame("evt_a"))
      feed(stream, article_frame("evt_b"))
      feed(stream, article_frame("evt_a")) # a hit: dropped, position unchanged
      feed(stream, article_frame("evt_c")) # evicts evt_a, the oldest
      feed(stream, article_frame("evt_a"))
      expect(delivered(stream).map(&:event_id)).to eq(%w[evt_a evt_b evt_c evt_a])
    end

    it "drops a replay and lets a new eventId for the same article through" do
      stream = stream_for
      feed(stream, article_frame("evt_1"))
      feed(stream, article_frame("evt_1"))
      feed(stream, article_frame("evt_2", event: "article.updated"))
      expect(delivered(stream).map { |e| [e.kind, e.event_id] }).to eq([%w[created evt_1], %w[updated evt_2]])
    end

    it "delivers a frame without eventId every time" do
      stream = stream_for
      2.times { feed(stream, { "event" => "article.created", "payloadVersion" => 3, "data" => article }) }
      expect(delivered(stream).size).to eq(2)
    end

    it "does not remember an article that could not be decoded" do
      stream = stream_for
      feed(stream, article_frame("evt_1").merge("data" => { "id" => 5 }))
      feed(stream, article_frame("evt_1"))
      expect(delivered(stream).map(&:event_id)).to eq(["evt_1"])
    end

    it "dedupe_cache_size 0 turns it off" do
      stream = stream_for(dedupe_cache_size: 0)
      3.times { feed(stream, article_frame("evt_1")) }
      expect(delivered(stream).size).to eq(3)
    end

    it "caps a larger dedupe_cache_size at 10000 with exactly one warning; 10000 and 0 do not warn" do
      log = StringIO.new
      logger = Logger.new(log)
      config = Finlight::Config.new(api_key: "k", dedupe_cache_size: 50_000, logger: logger)
      expect(config.dedupe_cache_size).to eq(10_000)
      expect(log.string.scan("dedupe_cache_size 50000 is above the maximum; using 10000").size).to eq(1)
      config.with(max_pages: 2) # the capped value is carried: no second warning
      expect(log.string.lines.size).to eq(1)

      quiet = StringIO.new
      Finlight::Config.new(api_key: "k", dedupe_cache_size: 10_000, logger: Logger.new(quiet))
      Finlight::Config.new(api_key: "k", dedupe_cache_size: 0, logger: Logger.new(quiet))
      expect(quiet.string).to eq("")
      expect(Finlight::Config.new(api_key: "k", dedupe_cache_size: 500).dedupe_cache_size).to eq(500)
    end

    it "still rejects a negative or non-integer dedupe_cache_size" do
      [-1, 1.5, "10"].each do |value|
        expect { Finlight::Config.new(api_key: "k", dedupe_cache_size: value) }
          .to raise_error(Finlight::ValidationError) { |e| expect(e.param).to eq("dedupe_cache_size") }
      end
    end

    it "keeps the cache over a reconnect (Review Focus 1)" do
      stream = client.stream(query: "x")
      items, thread = consume(stream)
      conn = server.next_connection
      conn.recv
      conn.send_frame(admitted_frame)
      conn.send_frame(article_frame("evt_1"))
      expect(items.pop(timeout: 3).event_id).to eq("evt_1")
      conn.close(1001)
      wait_until("the redial wait") { clock.next_deadline }
      clock.advance(clock.next_deadline - clock.now)
      conn2 = server.next_connection
      conn2.recv
      conn2.send_frame(admitted_frame)
      conn2.send_frame(article_frame("evt_1")) # the replayed initial push
      conn2.send_frame(article_frame("evt_2", event: "article.updated"))
      second = items.pop(timeout: 3)
      expect([second.kind, second.event_id]).to eq(%w[updated evt_2])
      expect(items.empty?).to be(true)
      stream.close
      thread.join(3)
    end

    it "does not share the cache between two streams of one client (Review Focus 2)" do
      shared = client
      one = shared.stream(include: ["companies"])
      two = shared.stream(include: ["events"])
      items_one, thread_one = consume(one)
      conn_one = server.next_connection
      conn_one.recv
      items_two, thread_two = consume(two)
      conn_two = server.next_connection
      conn_two.recv
      [conn_one, conn_two].each do |conn|
        conn.send_frame(admitted_frame)
        conn.send_frame(article_frame("evt_same"))
      end
      expect(items_one.pop(timeout: 3).event_id).to eq("evt_same")
      expect(items_two.pop(timeout: 3).event_id).to eq("evt_same")
      shared.close
      [thread_one, thread_two].each { |t| t.join(3) }
    end

    it "is safe when frames arrive from several threads" do
      stream = stream_for
      ids = (1..400).map { |n| "evt_#{n}" }
      threads = Array.new(4) { Thread.new { ids.each { |id| feed(stream, article_frame(id)) } } }
      threads.each(&:join)
      expect(delivered(stream).map(&:event_id).sort).to eq(ids.sort)
    end
  end

  describe "EventIdCache" do
    let(:cache_class) { FinlightInternal::EventIdCache }

    it "add returns false for a duplicate, size counts, clear forgets" do
      cache = cache_class.new(3)
      expect([cache.add("a"), cache.add("b"), cache.add("a")]).to eq([true, true, false])
      expect(cache.size).to eq(2)
      cache.clear
      expect([cache.size, cache.add("a")]).to eq([0, true])
    end

    it "capacity 0 stores nothing and always says new" do
      cache = cache_class.new(0)
      expect([cache.add("a"), cache.add("a"), cache.size]).to eq([true, true, 0])
    end
  end

  describe "errors[].issue" do
    it "is the detail's issue, else its constraints joined with a comma" do
      issues = FinlightInternal::ErrorParser.issues_from(
        [{ "field" => "a", "issue" => "unknown field", "constraints" => { "x" => "one" } },
         { "field" => "b", "constraints" => { "x" => "one", "y" => "two" } },
         { "field" => "c" }]
      )
      expect(issues.map(&:issue)).to eq(["unknown field", "one, two", nil])
    end
  end
end
