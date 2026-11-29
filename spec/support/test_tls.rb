# frozen_string_literal: true

require "openssl"

# A throwaway self-signed certificate for 127.0.0.1, made fresh for each test run. `store` trusts
# exactly this certificate; `server_context` serves it.
class TestTls
  attr_reader :cert, :key, :store

  def initialize(name: "127.0.0.1")
    @key = OpenSSL::PKey::EC.generate("prime256v1")
    @cert = OpenSSL::X509::Certificate.new
    @cert.version = 2
    @cert.serial = rand(1..(2**62))
    @cert.subject = @cert.issuer = OpenSSL::X509::Name.parse("/CN=#{name}")
    @cert.public_key = @key
    @cert.not_before = Time.now - 60
    @cert.not_after = Time.now + 3600
    extensions = OpenSSL::X509::ExtensionFactory.new
    extensions.subject_certificate = @cert
    extensions.issuer_certificate = @cert
    @cert.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
    @cert.add_extension(extensions.create_extension("subjectKeyIdentifier", "hash"))
    @cert.add_extension(extensions.create_extension("subjectAltName", "IP:#{name},DNS:localhost"))
    @cert.sign(@key, OpenSSL::Digest.new("SHA256"))
    @store = OpenSSL::X509::Store.new
    @store.add_cert(@cert)
  end

  def server_context
    context = OpenSSL::SSL::SSLContext.new
    context.cert = @cert
    context.key = @key
    context
  end
end
