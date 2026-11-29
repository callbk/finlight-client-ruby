# frozen_string_literal: true

# The default transport over wss:// against a local TLS server with a certificate made for this
# run. Runs on every Ruby of the CI matrix: the TLS handshake and the upgrade read wait on the
# socket, which must work without SSLSocket#wait_readable (openssl gem < 3.3, Ruby 3.2 and 3.3).
RSpec.describe "TLS dial (wss://)" do
  let(:tls) { TestTls.new }
  let(:server) { WsServer.new(tls: tls.server_context) }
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

  context "when the certificate is trusted" do
    # Only this run's certificate is trusted, and only during the example.
    before { stub_const("OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE", tls.store) }

    it "verifies the certificate, upgrades and streams articles" do
      expect(server.url).to start_with("wss://")
      stream = client.stream(query: "x")
      items, thread = consume(stream)
      conn = server.next_connection
      expect(conn.dial[:headers]).to include(["x-api-key", Kit::KEY])
      expect(conn.recv).to include("query" => "x")
      conn.send_frame(admitted_frame)
      conn.send_frame({ "event" => "article.created", "payloadVersion" => 3, "data" => article })
      expect(items.pop(timeout: 3).data.id).to eq(article["id"])
      stream.close
      expect(thread.join(3)).to be_truthy
      expect(thread.value).to be_nil
    end

    it "reads the body of a refused upgrade over TLS" do
      server.plan([401, '{"message":"Unauthorized"}'])
      _items, thread = consume(client.stream(query: "x"))
      expect(thread.join(3)).to be_truthy
      expect(thread.value).to be_a(Finlight::Error)
      expect(thread.value.message).not_to include("NoMethodError")
    end

    it "keeps the status and the body of a refused upgrade when the server drops the TLS connection" do
      # No Content-Length and no close_notify: OpenSSL reports "unexpected eof" at the end of the body.
      server.plan([403, '{"message":"Your subscription does not include WebSockets."}', :abrupt])
      _items, thread = consume(client.stream(query: "x"))
      expect(thread.join(3)).to be_truthy
      expect(thread.value).to be_a(Finlight::ForbiddenError)
      expect(thread.value.detail).to start_with("Your subscription does not include WebSockets")
    end
  end

  it "refuses a certificate it does not trust and reports why" do
    errors = Thread::Queue.new
    stream = client.stream(query: "x", on_error: ->(e) { errors << e })
    _items, thread = consume(stream)
    error = errors.pop(timeout: 3)
    stream.close
    thread.join(3)
    expect(error).to be_a(Finlight::NetworkError)
    expect(error.message).to include("OpenSSL::SSL::SSLError")
    expect(error.message).to match(/certificate verify failed/)
  end
end
