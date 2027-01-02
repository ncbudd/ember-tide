// The web app's modules expect a browser; the wording functions themselves do not. Just enough of one to load them.
const nothing = () => null;
globalThis.window = globalThis.window || { addEventListener: nothing, removeEventListener: nothing, matchMedia: () => ({ matches: false, addEventListener: nothing }), location: { href: "http://localhost/", origin: "http://localhost", hash: "", search: "", pathname: "/", protocol: "http:", host: "localhost" } };
globalThis.location = globalThis.location || globalThis.window.location;
globalThis.localStorage = globalThis.localStorage || { getItem: nothing, setItem: nothing, removeItem: nothing };
globalThis.sessionStorage = globalThis.sessionStorage || globalThis.localStorage;
globalThis.document = globalThis.document || { addEventListener: nothing, removeEventListener: nothing, documentElement: { classList: { add: nothing, remove: nothing, toggle: nothing }, style: {} }, visibilityState: "visible", querySelector: nothing, createElement: () => ({ style: {}, setAttribute: nothing, appendChild: nothing }) };
