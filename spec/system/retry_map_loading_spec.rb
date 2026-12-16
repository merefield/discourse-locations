# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Retry map loading" do
  fab!(:admin)
  fab!(:topic) { Fabricate(:topic, user: admin) }

  let(:topic_map_page) { PageObjects::Pages::TopicMap.new }

  before do
    SiteSetting.location_enabled = true
    SiteSetting.location_map_maker_cluster_enabled = true
    allow_any_instance_of(Locations::TopicLocation).to receive(:geocode)
    allow_any_instance_of(Locations::TopicLocation).to receive(:reverse_geocode)
    topic.custom_fields["location"] = {
      "geo_location" => {
        "lat" => "51.5",
        "lon" => "-0.1"
      }
    }
    topic.save_custom_fields(true)
    Locations::TopicLocation.create!(
      topic: topic,
      latitude: 51.5,
      longitude: -0.1
    )
    sign_in(admin)
  end

  %w[leaflet.js leaflet.markercluster.js].each do |script_name|
    it "lets the user retry when #{script_name} cannot be loaded" do
      page.driver.with_browser_page do |browser_page|
        browser_page.route(
          "**/plugins/discourse-locations/leaflet/#{script_name}",
          ->(route, _request) { route.fulfill(status: 503, body: "") },
          times: 1
        )
      end

      topic_map_page.visit_general

      expect(topic_map_page).to have_load_error
      topic_map_page.retry_loading

      expect(topic_map_page).to have_no_load_error
      expect(topic_map_page).to have_map
      expect(topic_map_page).to have_marker_count(1)
    end
  end
end
