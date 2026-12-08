import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { isDestroying } from "@ember/destroyable";
import { on } from "@ember/modifier";
import { action, computed } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import didUpdate from "@ember/render-modifiers/modifiers/did-update";
import { service } from "@ember/service";
import PluginOutlet from "discourse/components/plugin-outlet";
import lazyHash from "discourse/helpers/lazy-hash";
import { ajax } from "discourse/lib/ajax";
import { findOrResetCachedTopicList } from "discourse/lib/cached-topic-list";
import loadScript from "discourse/lib/load-script";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import {
  addCircleMarkersToMap,
  addMarkersToMap,
  generateMap,
  setupMap,
} from "../lib/map-utilities";
import {
  buildUsersMapRequestParams,
  normalizeUsersMapRequestParams,
} from "../lib/users-map-extension";

export default class LocationMapComponent extends Component {
  @service a11y;
  @service siteSettings;
  @service store;
  @service session;

  @tracked mapToggle = "expand";
  @tracked expanded = false;
  @tracked showAttribution = false;
  @tracked locations = this.args.locations || [];
  @tracked filteredLocations = [];
  @tracked mapType = "category";
  @tracked topic = {};
  @tracked topicList = {};
  @tracked user = {};
  @tracked userList = {};
  @tracked usersMapRequestParams = {};
  @tracked usersMapActiveSurface = null;
  @tracked mapObjs = {};
  @tracked markers = null;
  @tracked searchFilter = "";
  @tracked searchFilterType = "name";
  @tracked loadFailed = false;
  showExpand = !this.args.disableExpand;
  runSetup = true;

  @action
  async setup() {
    this.loadFailed = false;
    try {
      await Promise.all([
        this.getLocationData(),
        loadScript("/plugins/discourse-locations/leaflet/leaflet.js").then(() =>
          loadScript(
            "/plugins/discourse-locations/leaflet/leaflet.markercluster.js"
          )
        ),
      ]);
    } catch {
      if (!isDestroying(this)) {
        this.loadFailed = true;
        this.a11y.announce(i18n("map.load_error"), "assertive");
      }
      return;
    }

    if (isDestroying(this)) {
      return;
    }

    if (!this.mapObjs.map) {
      this.mapObjs = this.initializeMap();
    } else if (this.markers) {
      this.markers.clearLayers();
      this.markers = null;
    }
    this.onMapLoad();
    this.locations = [];
    this.gatherLocations();
    this.setupLocationMap();
  }

  get isTopicListType() {
    return this.args.mapType === "topicList";
  }

  get isUserListType() {
    return this.args.mapType === "userList";
  }

  get isMultipleLocations() {
    return (
      this.args.mapType === "topicList" || this.args.mapType === "userList"
    );
  }

  get hasAlternativeUsersMapSurface() {
    return this.isUserListType && this.usersMapActiveSurface !== null;
  }

  @action
  changeFilterType(event) {
    this.searchFilterType = event.target.value;
  }

  @action
  filterLocations(event) {
    this.searchFilter = event.target.value;

    this.refreshFilteredLocations();
  }

  @action
  clearSearchFilter() {
    if (!this.searchFilter) {
      return;
    }

    this.searchFilter = "";

    this.refreshFilteredLocations();
  }

  refreshFilteredLocations() {
    if (!this.mapObjs.map) {
      return;
    }

    if (this.markers) {
      this.markers.clearLayers();
      this.markers = null;
    }

    this.gatherLocations();

    this.setupLocationMap();

    // TODO handle sidebar
    // triggered in sidebar-container component in layouts plugin
  }

  @action
  setUsersMapRequestParams(requestParams = {}) {
    this.usersMapRequestParams = normalizeUsersMapRequestParams(requestParams);
  }

  @action
  setUsersMapActiveSurface(surface = null) {
    const nextSurface =
      typeof surface === "string" && surface.trim() ? surface.trim() : null;

    if (this.usersMapActiveSurface === nextSurface) {
      return;
    }

    this.usersMapActiveSurface = nextSurface;

    if (nextSurface === null && Object.keys(this.mapObjs).length) {
      requestAnimationFrame(() => this.setupLocationMap());
    }
  }

  async getLocationData() {
    const category = this.args.category;

    if (this.args.mapType === "topicList") {
      if (this.args.topicList) {
        this.topicList = this.args.topicList;
      } else if (category) {
        let filter = `c/${category.slug}/${category.id}`;
        if (this.args.noSubcategories) {
          filter += "/none";
        }
        filter += "/l/map";

        const cachedTopicList = this.session
          ? findOrResetCachedTopicList(this.session, filter)
          : null;

        this.topicList =
          cachedTopicList ||
          (await this.store.findFiltered("topicList", { filter }));
      } else {
        let result = await ajax("map.json");
        this.topicList = result.topic_list;
      }
    }

    if (this.args.mapType === "userList") {
      const params = buildUsersMapRequestParams(this.usersMapRequestParams);
      this.userList = await this.store.find("directoryItem", params);
    }
  }

  gatherLocations() {
    this.filteredLocations = [];
    // gather map data and prepare raw marker data
    this.mapType = this.args.mapType;
    this.topic = this.args.topic;
    this.user = this.args.user;

    if (
      this.args.locations &&
      this.locations.length !== this.args.locations.length
    ) {
      this.args.locations.forEach((l) => {
        if (l && this.validGeoLocation(l)) {
          this.locations.push(l);
        }
      });
    }

    if (this.addTopicMarker(this.args.topic, this.locations)) {
      this.filteredLocations.push(this.topicMarker(this.args.topic));
    }

    if (
      this.mapType === "topicList" &&
      this.topicList &&
      this.topicList.topics
    ) {
      this.topicList.topics.forEach((t) => {
        if (this.addTopicMarker(t, this.locations)) {
          this.filteredLocations.push(this.topicMarker(t));
        }
      });
    }

    if (
      this.mapType === "user" &&
      this.addUserMarker(this.user, this.locations)
    ) {
      this.filteredLocations.push(this.userMarker(this.user));
    }

    if (this.mapType === "userList" && this.userList) {
      (this.userList.content || this.userList).forEach((u) => {
        if (this.addUserMarker(u.user, this.locations)) {
          this.filteredLocations.push(this.userMarker(u.user));
        }
      });
    }
  }

  addTopicMarker(topic) {
    // confirm if topic marker to the data should be added
    if (
      !topic ||
      !topic.location ||
      !topic.location.geo_location ||
      !this.validGeoLocation(topic.location.geo_location) ||
      topic.location.hide_marker ||
      this.locations.find((l) => l["topic_id"] === topic.id)
    ) {
      return false;
    }
    if (this.isTopicListType) {
      if (this.searchFilter !== "") {
        if (this.searchFilterType === "name") {
          if (topic.location.name) {
            if (
              !(
                topic.location.name
                  .toLowerCase()
                  .indexOf(this.searchFilter.toLowerCase()) > -1
              )
            ) {
              return false;
            }
          } else {
            return false;
          }
        }
        if (this.searchFilterType === "address") {
          if (topic.location.address) {
            if (
              !(
                topic.location.address
                  .toLowerCase()
                  .indexOf(this.searchFilter.toLowerCase()) > -1
              )
            ) {
              return false;
            }
          } else {
            return false;
          }
        }
        if (this.searchFilterType === "city") {
          if (topic.location.city) {
            if (
              !(
                topic.location.city
                  .toLowerCase()
                  .indexOf(this.searchFilter.toLowerCase()) > -1
              )
            ) {
              return false;
            }
          } else {
            return false;
          }
        }
        if (this.searchFilterType === "street") {
          if (topic.location.street) {
            if (
              !(
                topic.location.street
                  .toLowerCase()
                  .indexOf(this.searchFilter.toLowerCase()) > -1
              )
            ) {
              return false;
            }
          } else {
            return false;
          }
        }
      }
    }
    // confirmed
    return true;
  }

  addUserMarker(user) {
    if (
      !user ||
      !this.validGeoLocation(user.geo_location) ||
      this.locations.find((l) => l["user_id"] === user.id)
    ) {
      return false;
    }
    if (this.searchFilter !== "") {
      if (
        this.searchFilterType === "username" &&
        !(
          user.username.toLowerCase().indexOf(this.searchFilter.toLowerCase()) >
          -1
        )
      ) {
        return false;
      }
      if (
        this.searchFilterType === "name" &&
        !(
          user.name &&
          user.name.toLowerCase().indexOf(this.searchFilter.toLowerCase()) > -1
        )
      ) {
        return false;
      }
    }

    //confirmed
    return true;
  }

  parseGeoLocation(geoLocation) {
    if (!geoLocation || geoLocation === "{}") {
      return null;
    }

    if (typeof geoLocation === "object") {
      return Object.keys(geoLocation).length ? geoLocation : null;
    }

    if (typeof geoLocation === "string") {
      try {
        const parsed = JSON.parse(geoLocation);
        return parsed &&
          typeof parsed === "object" &&
          Object.keys(parsed).length
          ? parsed
          : null;
      } catch {
        return null;
      }
    }

    return null;
  }

  validGeoLocation(geoLocation) {
    const geo = this.parseGeoLocation(geoLocation);
    return !!(geo && geo.lat && geo.lon);
  }

  topicMarker(topic) {
    let location = topic.location;

    if (!location["marker"] && !location["circle_marker"]) {
      location["marker"] = {
        title: topic.fancy_title,
        routeTo: `/t/${topic.slug}/${topic.id}`,
      };
    }

    if (
      this.siteSettings.location_map_marker_category_color &&
      topic.category &&
      topic.category.color
    ) {
      location["marker"]["color"] = topic.category.color;
      location["marker"]["class"] = topic.category.slug;
    }

    location["topic_id"] = topic.id;

    return location;
  }

  userMarker(user) {
    let location = {};

    location["marker"] = {
      title: user.username,
      avatar: user.avatar_template,
      routeTo: "/u/" + user.username,
    };

    location["user_id"] = user.id;

    location["geo_location"] = this.parseGeoLocation(user.geo_location);

    return location;
  }

  locationPresent(locations, location) {
    return (
      locations.filter((l) => {
        if (!location.geo_location) {
          return false;
        }
        if (location.geo_location.lat && location.geo_location.lon) {
          return (
            l.geo_location.lat === location.geo_location.lat &&
            l.geo_location.lon === location.geo_location.lon
          );
        } else if (location.geo_location.boundingbox) {
          return (
            l.geo_location.boundingbox === location.geo_location.boundingbox
          );
        }
      }).length > 0
    );
  }

  addMarkers() {
    const map = this.mapObjs.map;
    const filteredLocations = this.filteredLocations;
    const settings = this.siteSettings;

    let rawMarkers = [];
    let rawCircleMarkers = [];

    if (filteredLocations && filteredLocations.length > 0) {
      filteredLocations.forEach((l) => {
        if (l && l.geo_location) {
          const geo = this.parseGeoLocation(l.geo_location);
          if (!geo) {
            return;
          }

          let marker = {
            lat: geo.lat,
            lon: geo.lon,
            options: {},
          };

          if (l.marker) {
            marker["options"] = l.marker;
            rawMarkers.push(marker);
          }

          if (l.circle_marker) {
            marker["options"] = l.circle_marker;
            rawCircleMarkers.push(marker);
          }
        }
      });
    }

    let markers = null;

    if (rawCircleMarkers && rawCircleMarkers.length > 0) {
      addCircleMarkersToMap(rawCircleMarkers, map, this);
    }

    if (rawMarkers && rawMarkers.length > 0) {
      markers = addMarkersToMap(
        rawMarkers,
        map,
        settings.location_map_maker_cluster_enabled,
        settings.location_map_marker_cluster_multiplier,
        settings.location_user_avatar,
        settings.location_hide_labels
      );
    }

    return markers;
  }

  setupLocationMap() {
    // setup map

    const mapObjs = this.mapObjs;
    const map = mapObjs.map;
    this.markers = this.addMarkers();
    // const topic = this.args.topic;
    const category = this.args.category;
    const zoom = this.zoom;
    const center = this.args.center;
    let boundingbox = null;

    if (
      category &&
      category.custom_fields.location &&
      category.custom_fields.location.geo_location &&
      category.custom_fields.location.geo_location.boundingbox
    ) {
      boundingbox = category.custom_fields.location.geo_location.boundingbox;
    }

    if (
      this.args.topic &&
      this.args.topic.location &&
      this.args.topic.location.geo_location &&
      this.args.topic.location.geo_location.boundingbox
    ) {
      boundingbox = this.args.topic.location.geo_location.boundingbox;
    }

    map.invalidateSize(false);
    setupMap(map, this.markers, boundingbox, zoom, center, this.siteSettings);
    //map.invalidateSize();
  }

  @action
  toggleAttribution() {
    const map = this.mapObjs.map;
    const attribution = this.mapObjs.attribution;

    if (!this.showAttribution) {
      map.addControl(attribution);
    } else {
      if (
        document.querySelector(".locations-map .leaflet-control-attribution")
          ?.offsetParent
      ) {
        map.removeControl(attribution);
      }
    }

    this.showAttribution = !this.showAttribution;
  }

  @computed("args.category")
  get showEditButton() {
    return false;
    // TODO
    //return this.args.category && this.args.category.can_edit;
  }

  @action
  toggleExpand() {
    const map = this.mapObjs.map;
    this.expanded = !this.expanded;

    if (this.expanded) {
      this.mapToggle = "compress";
      this.afterMapResize(() => {
        map.setZoom(this.siteSettings.location_map_expanded_zoom);
      });
    } else {
      this.mapToggle = "expand";
      this.afterMapResize(() => this.setupLocationMap());
    }
  }

  afterMapResize(callback) {
    requestAnimationFrame(() => {
      requestAnimationFrame(() => {
        this.mapObjs.map.invalidateSize({ pan: false });
        callback?.();
        this.mapObjs.map.invalidateSize({ pan: false });
      });
    });
  }

  // TODO
  // @action
  // editCategory() {
  //   const appRoute = this.register.lookup("route:application");
  //   appRoute.send("editCategory", this.category);
  // };

  onMapLoad() {
    // find our container
    const locationsMapDiv = document.getElementById("locations-map");

    // check if there's a map in it
    const mapContainerDivs =
      locationsMapDiv.querySelector(".leaflet-container");

    // if not add it
    if (mapContainerDivs === null) {
      locationsMapDiv.appendChild(this.mapObjs.element);
    }
  }

  initializeMap() {
    // initialise map
    let mapObjs;

    const center = this.args.center;
    const clickable = this.args.clickable;
    const zoom = this.args.zoom;
    let opts = {};
    if (zoom) {
      opts["zoom"] = zoom;
    }
    if (center) {
      opts["center"] = center;
    }
    if (clickable) {
      opts["clickable"] = clickable;
    }

    mapObjs = generateMap(this.siteSettings, opts);

    return mapObjs;
  }

  //TODO
  // if (attrs.showAvatar && user) {
  //   let size = state.expanded ? "large" : "medium";
  //   contents.push(
  //     h(
  //       "a.avatar-wrapper",
  //       {
  //         attributes: { "data-user-card": user.get("username") },
  //       },
  //       avatarImg(size, {
  //         template: user.get("avatar_template"),
  //         username: user.get("username"),
  //       })
  //     )
  //   );
  // }

  //TODO
  // if (attrs.extraWidgets) {
  //   const extraWidgets = attrs.extraWidgets.map((w) => {
  //     return this.attach(w.widget, w.attrs);
  //   });
  //   contents.push(...extraWidgets);
  // }

  <template>
    <div
      {{didInsert this.setup}}
      {{didUpdate this.setup @category}}
      {{didUpdate this.setup this.usersMapRequestParams}}
      id="locations-map"
      class="locations-map
        {{if this.loadFailed 'has-load-error'}}
        {{if this.expanded 'expanded'}}
        {{if this.hasAlternativeUsersMapSurface 'has-alternative-surface'}}"
    >
      {{#if this.loadFailed}}
        <div class="locations-map__error alert alert-error">
          <span>{{i18n "map.load_error"}}</span>
          <DButton
            class="locations-map__retry btn-default"
            @action={{this.setup}}
            @label="map.retry"
          />
        </div>
      {{/if}}
      {{#if this.showExpand}}
        <button
          class="widget-button btn btn-map map-expand"
          type="button"
          disabled={{unless this.mapObjs.map true}}
          {{on "click" this.toggleExpand}}
        >{{dIcon this.mapToggle}}</button>
      {{/if}}
      <button
        class="widget-button btn btn-map map-attribution"
        type="button"
        disabled={{unless this.mapObjs.map true}}
        {{on "click" this.toggleAttribution}}
      >{{dIcon "info"}}</button>
      {{#if this.showEditButton}}
        <button
          class="widget-button btn btn-map category-edit"
          type="button"
          {{on "click" this.editCategory}}
        >{{dIcon "wrench"}}</button>
      {{/if}}
      <div class="map-search">
        {{#if this.isMultipleLocations}}
          {{#if this.isUserListType}}
            <PluginOutlet
              @name="locations-users-map-controls"
              @outletArgs={{lazyHash
                activeSurface=this.usersMapActiveSurface
                requestParams=this.usersMapRequestParams
                setActiveSurface=this.setUsersMapActiveSurface
                setRequestParams=this.setUsersMapRequestParams
              }}
            />
          {{/if}}
          <input
            type="text"
            value={{this.searchFilter}}
            {{on "input" this.filterLocations}}
          />
          <span class="search-filter-type">
            <span>
              <label for="name">
                <input
                  type="radio"
                  id="name"
                  name="filter_type"
                  value="name"
                  {{on "input" this.changeFilterType}}
                  checked="checked"
                />
                {{i18n "map.search.name"}}
              </label>
            </span>
            {{#if this.isUserListType}}
              <span>
                <label for="username">
                  <input
                    type="radio"
                    id="username"
                    name="filter_type"
                    value="username"
                    {{on "input" this.changeFilterType}}
                  />
                  {{i18n "map.search.username"}}
                </label>
              </span>
            {{/if}}
            {{#if this.isTopicListType}}
              <span>
                <label for="address">
                  <input
                    type="radio"
                    id="address"
                    name="filter_type"
                    value="address"
                    {{on "input" this.changeFilterType}}
                  />
                  {{i18n "map.search.address"}}
                </label>
              </span>
              <span>
                <label for="street">
                  <input
                    type="radio"
                    id="street"
                    name="filter_type"
                    value="street"
                    {{on "input" this.changeFilterType}}
                  />
                  {{i18n "map.search.street"}}
                </label>
              </span>
              <span>
                <label for="city">
                  <input
                    type="radio"
                    id="city"
                    name="filter_type"
                    value="city"
                    {{on "input" this.changeFilterType}}
                  />
                  {{i18n "map.search.city"}}
                </label>
              </span>
            {{/if}}
          </span>
        {{/if}}
      </div>
      {{#if this.isUserListType}}
        <PluginOutlet
          @name="locations-users-map-surface"
          @outletArgs={{lazyHash
            activeSurface=this.usersMapActiveSurface
            clearSearchFilter=this.clearSearchFilter
            locations=this.filteredLocations
            searchFilter=this.searchFilter
            setActiveSurface=this.setUsersMapActiveSurface
          }}
        />
      {{/if}}
    </div>
  </template>
}
