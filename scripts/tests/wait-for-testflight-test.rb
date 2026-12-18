# 等待 TestFlight 腳本挑 app 的規則(#1428 後正式 build 等不到):
# App Store Connect 的 filter[bundleId] 會把 com.raychiu.purrdr.beta 一起回來,
# 只取第一筆就可能挑到 Beta App,永遠等不到正式 build。一定要 bundle id 完全相同。
require "minitest/autorun"
require_relative "../wait-for-testflight"

class WaitForTestFlightAppSelectionTest < Minitest::Test
  def app(id, bundle_id)
    { "id" => id, "attributes" => { "bundleId" => bundle_id } }
  end

  def test_picks_exact_bundle_id_even_when_beta_comes_first
    data = [app("beta", "com.raychiu.purrdr.beta"), app("prod", "com.raychiu.purrdr")]
    assert_equal "prod", TestFlightStatus.matching_app_id(data, "com.raychiu.purrdr")
  end

  def test_picks_beta_when_asked_for_beta
    data = [app("prod", "com.raychiu.purrdr"), app("beta", "com.raychiu.purrdr.beta")]
    assert_equal "beta", TestFlightStatus.matching_app_id(data, "com.raychiu.purrdr.beta")
  end

  def test_no_exact_match_raises
    data = [app("beta", "com.raychiu.purrdr.beta")]
    error = assert_raises(RuntimeError) { TestFlightStatus.matching_app_id(data, "com.raychiu.purrdr") }
    assert_match "com.raychiu.purrdr", error.message
  end
end
