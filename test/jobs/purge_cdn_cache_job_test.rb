require "test_helper"

class PurgeCdnCacheJobTest < ActiveSupport::TestCase
  test "a takedown purges the admin preview's copy too" do
    ENV["CF_ZONE_ID"] = "zone"
    ENV["CF_API_TOKEN"] = "token"
    sent = nil
    post = Net::HTTP.method(:post)
    Net::HTTP.define_singleton_method(:post) { |_uri, body, _headers| sent = JSON.parse(body); Net::HTTPOK.new("1.1", "200", "OK") }

    PurgeCdnCacheJob.perform_now("abc")

    url = "https://abc.#{Rails.configuration.x.content_host}/"
    assert_equal [ url, "#{url}?preview=1" ], sent["files"]
  ensure
    Net::HTTP.define_singleton_method(:post, post) if post
    ENV.delete("CF_ZONE_ID")
    ENV.delete("CF_API_TOKEN")
  end
end
