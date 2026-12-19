# React on Rails Pro

[![License](https://img.shields.io/badge/license-Commercial-blue.svg)](./LICENSE)
[![Build Integration Tests](https://github.com/shakacode/react_on_rails/actions/workflows/pro-integration-tests.yml/badge.svg)](https://github.com/shakacode/react_on_rails/actions/workflows/pro-integration-tests.yml)
[![Build Package Tests](https://github.com/shakacode/react_on_rails/actions/workflows/pro-test-package-and-gem.yml/badge.svg)](https://github.com/shakacode/react_on_rails/actions/workflows/pro-test-package-and-gem.yml)

**Performance enhancements and advanced features for [React on Rails](https://github.com/shakacode/react_on_rails).**

_See the [CHANGELOG](./CHANGELOG.md) for release updates and **upgrade** details._

---

## 📋 Table of Contents

- [What is React on Rails Pro?](#-what-is-react-on-rails-pro)
- [License](#-license)
- [Why Use Pro?](#-why-use-pro)
- [Key Features](#-key-features)
- [Requirements](#-requirements)
- [Getting Started](#-getting-started)
- [Documentation](#-documentation)
- [Examples](#-examples)
- [Support & Contact](#-support--contact)
- [FAQ](#-faq)

---

## 🎯 What is React on Rails Pro?

React on Rails Pro is a **commercial extension** to the open-source [React on Rails](https://github.com/shakacode/react_on_rails) gem that provides advanced performance optimizations and enterprise features for Rails applications using React.

**Key Points:**

1. **Requires**: [React on Rails](https://github.com/shakacode/react_on_rails) as a foundation
2. **Location**: Part of the React on Rails monorepo at `react_on_rails_pro/`
3. **License terms**: The ShakaStack License, version 1.0, applied to React on Rails Pro. Development, test, CI, and staging are free when preparing an application before production. Covered production use requires ShakaStack Pro unless a free use applies.
4. **License key**: No license key is needed to run Pro

### How It Relates to React on Rails

```
┌─────────────────────────────────────────────────┐
│ React on Rails Pro (this package)               │
│ • SSR performance enhancements                  │
│ • React Server Components                       │
│ • Advanced caching                              │
│ • Node.js rendering pool                        │
└─────────────────────────────────────────────────┘
                      ↓
┌─────────────────────────────────────────────────┐
│ React on Rails (open-source, required)          │
│ • Basic SSR                                     │
│ • Component registration                        │
│ • Rails integration                             │
└─────────────────────────────────────────────────┘
```

---

## 📜 License

### The ShakaStack License

React on Rails Pro is free in development, test, CI, and staging when used solely to prepare an application before production.
Production use that serves real users or supports a live application requires
ShakaStack Pro unless a free use applies. To qualify for free production use,
your whole organization, including affiliates, must meet all three limits:
fewer than 10 people, under US $1M revenue in the last twelve months, and under
US $1M in outside capital raised ever. Charities, educational institutions,
and hospitals are free at any size.

ShakaStack Pro includes React on Rails Pro, ShakaPerf, and Inertia Rails SSR
Cache for every affiliate, application, environment, repository, and developer.
There is no limit on headcount or revenue. It costs US $1,800 per year per
organization at [pro.reactonrails.com](https://pro.reactonrails.com/) with Slack
support. An active React on Rails Pro subscription already counts as ShakaStack
Pro. ShakaPerf has its own free use rules, including for CI. No key is needed
to run React on Rails Pro; a key only marks pages `Licensed`. See
[The ShakaStack License, version 1.0, applied to React on Rails Pro](https://github.com/shakacode/react_on_rails/blob/main/REACT-ON-RAILS-PRO-LICENSE.md)
and the [ShakaStack Pro coverage notice](https://github.com/shakacode/commercial-licensing/blob/main/license/notices/2026-11-shakastack-pro-coverage.md).

### License Setup

If your organization subscribes, configure its optional key through Rails credentials:

```ruby
ReactOnRailsPro.configure do |config|
  config.license_token = Rails.application.credentials.dig(:react_on_rails_pro, :license_token)
end
```

Or set the environment variable:

```bash
export REACT_ON_RAILS_PRO_LICENSE="eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9..."
```

A standalone Node renderer cannot read Rails credentials, so pass the same token through its `licenseToken` option or
environment when you use that deployment mode.

**📖 Detailed setup instructions**: See [LICENSE_SETUP.md](./LICENSE_SETUP.md) for complete configuration guide, team setup, and troubleshooting.

---

## 🚀 Why Use Pro?

### Real-World Performance Gains

React on Rails Pro delivers **measurable performance improvements** for production applications:

**Case Study: Popmenu**

- **73% decrease** in average response times
- **20-25% reduction** in Heroku costs
- **Tens of millions** of SSR requests served daily
- [Read the full case study →](https://www.shakacode.com/recent-work/popmenu/)

### When You Need Pro

Consider React on Rails Pro if you:

- ✅ Need **faster server-side rendering** for SEO and initial page loads
- ✅ Want **advanced caching** to reduce server load
- ✅ Require **React Server Components** (RSC) support
- ✅ Need **streaming SSR** for progressive rendering
- ✅ Want **code splitting** with React Router or loadable-components
- ✅ Have **high-traffic applications** where performance matters
- ✅ Need **professional support** for your Rails + React stack

### Pro vs. Open Source

| Feature                 | Open Source | Pro |
| ----------------------- | ----------- | --- |
| Basic SSR               | ✅          | ✅  |
| Component Registration  | ✅          | ✅  |
| Rails Integration       | ✅          | ✅  |
| Fragment Caching        | ❌          | ✅  |
| Prerender Caching       | ❌          | ✅  |
| Proper Node Renderer    | ❌          | ✅  |
| React Server Components | ❌          | ✅  |
| Streaming SSR           | ❌          | ✅  |
| Code Splitting (SSR)    | ❌          | ✅  |
| Bundle Caching          | ❌          | ✅  |
| Professional Support    | ❌          | ✅  |

---

## ✨ Key Features

### 1. Fragment Caching

Cache React components at the Rails view layer with intelligent cache key generation.

```ruby
# Cache component output with automatic cache key from props
<%= cached_react_component("UserProfile", cache_key: [@user]) do
  { user_id: @user.id }
end %>

# Lazy evaluation of props - only evaluated on cache miss
<%= cached_react_component("ExpensiveComponent", cache_key: [@user, @post]) do
  expensive_calculation
end %>
```

**Benefits:**

- Reduces server rendering time by 80%+ for repeated renders
- Automatic cache invalidation based on props
- Works with Rails fragment caching infrastructure

**📖 Learn more**: [docs/oss/building-features/caching.md](../docs/oss/building-features/caching.md)

### 2. Prerender Caching

Cache the JavaScript evaluation results on the Node.js side.

```ruby
# In config/initializers/react_on_rails_pro.rb
ReactOnRailsPro.configure do |config|
  config.prerender_caching = true
end
```

**Benefits:**

- Dramatically reduces Node.js CPU usage
- Caches across multiple requests
- Complements fragment caching for maximum performance

**📖 Learn more**: [docs/oss/building-features/caching.md](../docs/oss/building-features/caching.md)

### 3. React on Rails Pro Node Renderer

High-performance standalone Node.js server for server-side rendering with connection pooling and automatic worker management.

**Key Advantages:**

- **Parallel rendering**: Multiple worker processes for concurrent SSR
- **Memory management**: Automatic worker restarts to prevent leaks
- **Workload-dependent performance**: Persistent worker processes support concurrent SSR;
  [benchmark your own pages](../docs/oss/core-concepts/performance-benchmarks.md) rather than relying on a headline multiple
- **Loadable Components**: Full support for code splitting with SSR

**Example Configuration:**

```javascript
// node-renderer.js
const path = require('path');
const { reactOnRailsProNodeRenderer } = require('react-on-rails-pro-node-renderer');

reactOnRailsProNodeRenderer({
  serverBundleCachePath: path.resolve(__dirname, '.node-renderer-bundles'),
  port: 3800,
  workersCount: 4,
  supportModules: true, // Required for loadable-components
});
```

**📖 Learn more**: [docs/oss/building-features/node-renderer/basics.md](../docs/oss/building-features/node-renderer/basics.md)

### 4. React Server Components (RSC)

React Server Components are a supported GA feature of React on Rails Pro since 17.0.0 (released 2026-07-16). RSC requires the Node renderer and a supported set of React, React DOM, and `react-on-rails-rsc` versions. React 19.2.x works from Pro 17.0, and React 19.3 needs Pro 17.2 or later. Use React and React DOM 19.2.9 or later on 19.2.x, or 19.3.1 or later on 19.3.x, and refresh the lockfile so every `react-server-dom-webpack` copy is patched against React's October 2026 RSC advisories. See the [supported version sets](https://reactonrails.com/docs/pro/react-server-components/#requirements).

```ruby
# Stream React Server Components
<%= stream_react_component("MyServerComponent", props: @props) %>

# Or with caching
<%= cached_stream_react_component("MyServerComponent", props: @props) %>
```

**Benefits:**

- Reduce JavaScript bundle size
- Fetch data on the server
- Progressive rendering with Suspense
- Automatic code splitting

**📖 Learn more**: [React Server Components docs](https://reactonrails.com/docs/pro/react-server-components/)

### 5. Bundle Caching

Speed up webpack rebuilds by caching unchanged bundles.

**Benefits:**

- **Faster CI/CD**: Skip rebuilding unchanged bundles
- **Faster development**: Hot reload only what changed
- **Lower costs**: Reduce build server time

**📖 Learn more**: [docs/oss/building-features/bundle-caching.md](../docs/oss/building-features/bundle-caching.md)

### 6. Global State Management

Prevent state leaks between SSR requests.

```ruby
ReactOnRailsPro.configure do |config|
  # Run JavaScript before each render to clear global state
  config.ssr_pre_hook_js = "global.myLeakyLib && global.myLeakyLib.reset();"
end
```

**📖 Learn more**: [docs/oss/configuration/configuration-pro.md](../docs/oss/configuration/configuration-pro.md)

---

## 📋 Requirements

### Prerequisites

- **Ruby**: >= 3.3
- **Rails**: >= 6.0 (recommended: 7.0+)
- **React on Rails**: >= 11.0.7 (recommended: latest)
- **Node.js**: >= 18 (for Node Renderer)
- **React**: >= 16.8 (streaming SSR needs 18+; RSC needs patched React and React DOM, 19.2.9+ or 19.3.1+)

### Compatibility Matrix

| React on Rails Pro | React on Rails | Rails  | Ruby   | React   |
| ------------------ | -------------- | ------ | ------ | ------- |
| 16.x               | >= 16.0        | >= 7.0 | >= 3.3 | >= 18   |
| 3.x                | >= 13.0        | >= 6.0 | >= 3.0 | >= 16.8 |

> **Note:** Pro version numbers were aligned with the core gem starting at 16.2.0. Pro 16.x is the direct successor to Pro 3.x/4.x.

**📖 Check compatibility**: See [CHANGELOG.md](./CHANGELOG.md) for version-specific requirements

---

## 🏁 Getting Started

### Quick Start

React on Rails Pro is free in development, test, CI, and staging when used solely
to prepare an application before production. Covered production use
requires ShakaStack Pro unless a free use applies. No key is needed to run Pro.
See [the license](./LICENSE) for the complete terms.

**1. Install the Gem**

Since React on Rails Pro is part of the public monorepo, you can install it directly from GitHub:

```ruby
# Gemfile
gem 'react_on_rails_pro', '~> 16.0'
```

Then run:

```bash
bundle install
```

**2. Configure (Optional)**

Create `config/initializers/react_on_rails_pro.rb`:

```ruby
ReactOnRailsPro.configure do |config|
  # Enable prerender caching for performance
  config.prerender_caching = true
end
```

**3. Verify Installation**

```bash
rails console
> ReactOnRails::Utils.react_on_rails_pro?
# => true
```

**🎉 Done!** You're now using React on Rails Pro.

### Next Steps

- **Enable caching**: See [docs/oss/building-features/caching.md](../docs/oss/building-features/caching.md)
- **Set up Node Renderer**: See [docs/oss/building-features/node-renderer/basics.md](../docs/oss/building-features/node-renderer/basics.md)
- **Optimize performance**: See [docs/oss/configuration/configuration-pro.md](../docs/oss/configuration/configuration-pro.md)
- **Set up for your team**: See [LICENSE_SETUP.md](./LICENSE_SETUP.md#team-setup)

---

## 📚 Documentation

### Installation & Setup

- **[Installation Guide](../docs/pro/installation.md)** - Detailed installation instructions
- **[License Setup](./LICENSE_SETUP.md)** - Complete license configuration guide
- **[Configuration Reference](../docs/oss/configuration/configuration-pro.md)** - All configuration options

### Features

- **[Caching Guide](../docs/oss/building-features/caching.md)** - Prerender and fragment caching
- **[Bundle Caching](../docs/oss/building-features/bundle-caching.md)** - Speed up webpack builds
- **[Node Renderer Basics](../docs/oss/building-features/node-renderer/basics.md)** - Standalone Node.js server
- **[Node Renderer Configuration](../docs/oss/building-features/node-renderer/js-configuration.md)** - JavaScript config
- **[Code Splitting](../docs/oss/building-features/code-splitting.md)** - Loadable components with SSR

### API Reference

- **[Ruby API](../docs/oss/api-reference/ruby-api-pro.md)** - Helper methods and utilities
- **[CHANGELOG](./CHANGELOG.md)** - Version history and upgrade notes

### Upgrading

- **[CHANGELOG](./CHANGELOG.md)** - See "Changed (Breaking)" sections for migration steps
- **Contact Support**: For upgrade assistance, email [justin@shakacode.com](mailto:justin@shakacode.com)

---

## 💡 Examples

### Example Application

The **Pro dummy app** demonstrates all features in action:

**Location**: [spec/dummy](./spec/dummy) (in this monorepo)

**Features Demonstrated**:

1. ✅ Fragment caching with `cached_react_component`
2. ✅ Prerender caching configuration
3. ✅ Node Renderer with loadable-components
4. ✅ Streaming SSR (React 18+)
5. ✅ React Server Components
6. ✅ Code splitting with SSR
7. ✅ HMR with loadable-components

**Running the Example**:

```bash
# From the monorepo root
cd react_on_rails_pro/spec/dummy
bundle install
yarn install

# Start the Rails app
bin/dev
```

Visit `http://localhost:3000` to see the examples.

**📖 Learn more**: See [spec/dummy/README.md](./spec/dummy/README.md)

### Real-World Examples

Check out these production applications using React on Rails Pro:

- **[Popmenu](https://www.shakacode.com/recent-work/popmenu/)** - Restaurant digital marketing platform (case study)

---

## 💬 Support & Contact

### Getting Help

- **📧 Email Support**: [support@shakacode.com](mailto:support@shakacode.com)
- **💼 Sales & Licensing**: [contact@shakacode.com](mailto:contact@shakacode.com)
- **📖 Documentation**: [docs/pro/](../docs/pro/)
- **🐛 Found a Bug?**: Email [support@shakacode.com](mailto:support@shakacode.com) (for Pro customers)

### Professional Services

Need help with your React on Rails project?

**ShakaCode offers**:

- 🚀 Performance optimization
- ⬆️ React on Rails upgrades
- 🏗️ Architecture consulting
- 🎓 Team training
- 🔧 Custom development

**[Book a consultation →](https://meetings.hubspot.com/justingordon/30-minute-consultation)** with Justin Gordon, creator of React on Rails.

### About ShakaCode

React on Rails Pro is developed and maintained by [ShakaCode](https://www.shakacode.com), the team behind:

- **[React on Rails](https://github.com/shakacode/react_on_rails)** - Open-source Rails + React integration
- **[Shakapacker](https://github.com/shakacode/shakapacker)** - Official successor to rails/webpacker
- **[Control Plane Flow](https://github.com/shakacode/control-plane-flow/)** - Heroku alternative with Kubernetes

---

## ❓ FAQ

### Licensing Questions

**Q: Do I need a license to try React on Rails Pro?**

A: No key is needed to run Pro. Development, test, CI, and staging are free for
everyone when used solely to prepare an application before production. Covered
production use requires ShakaStack Pro unless a free use applies.

**Q: How much does a production subscription cost?**

A: ShakaStack Pro costs $1,800 per year per organization and includes React on
Rails Pro, ShakaPerf, and Inertia Rails SSR Cache for every affiliate,
application, environment, repository, and developer with no size limit.
Subscribe at
[pro.reactonrails.com](https://pro.reactonrails.com/).

### Technical Questions

**Q: What's the difference between Pro and open-source React on Rails?**

A: Pro adds performance features on top of the open-source gem:

- Advanced caching (fragment + prerender)
- Proper Node.js rendering pool
- React Server Components
- Streaming SSR
- Immediate hydration
- Code splitting with SSR support

[See full comparison →](#pro-vs-open-source)

**Q: Do I need the Node Renderer?**

A: No, it's optional but recommended. The Node Renderer provides the best performance for high-traffic sites and is required for:

- Loadable-components with SSR
- React Server Components
- Streaming SSR

For apps that do not require advanced performance features, ExecJS (the default) works fine.

**Q: Is React on Rails Pro compatible with my React version?**

A: Pro works with React 16.8+. Streaming SSR needs React 18+. React Server Components need React and React DOM 19.2.9 or later on 19.2.x, or 19.3.1 or later on 19.3.x with Pro 17.2 or later. [See requirements →](#requirements)

**Q: Can I use Pro with Vite instead of Webpack/Shakapacker?**

A: The Node Renderer currently expects webpack bundles. For Vite support, contact [justin@shakacode.com](mailto:justin@shakacode.com).

**Q: Does Pro work with TypeScript?**

A: Yes! Pro works seamlessly with TypeScript applications.

**Q: How do I upgrade from an older Pro version?**

A: Check the [CHANGELOG](./CHANGELOG.md) for breaking changes and migration steps. For major upgrades, we recommend professional support: [justin@shakacode.com](mailto:justin@shakacode.com)

### Getting Started Questions

**Q: Where do I start?**

A: Follow our [Quick Start guide](#-getting-started). No license key is needed to run Pro.

**Q: Can I try Pro before buying?**

A: Yes. Development, test, CI, staging, and a 45-day production evaluation are free for every organization. Just install and start using it.

**Q: Is there a demo application?**

A: Yes! The [spec/dummy](./spec/dummy) app demonstrates all Pro features. [See examples →](#-examples)

---

## 📄 License

The complete terms are in [The ShakaStack License, version 1.0, applied to
React on Rails Pro](./LICENSE). Earlier releases keep the terms they shipped
with.

Questions: [contact@shakacode.com](mailto:contact@shakacode.com).

---

## 🤝 Contributing

React on Rails Pro is part of the React on Rails monorepo. For contribution guidelines, see:

- **[CONTRIBUTING.md](./CONTRIBUTING.md)** - Pro-specific contribution guide
- **[Main CONTRIBUTING.md](../CONTRIBUTING.md)** - General contribution guidelines

**Note**: Pro features are developed by the ShakaCode team and licensed customers only.

---

<p align="center">
  Made with ❤️ by <a href="https://www.shakacode.com">ShakaCode</a>
</p>

<p align="center">
  <a href="https://www.shakacode.com">
    <img src="https://user-images.githubusercontent.com/10421828/79436256-517d0500-7fd9-11ea-9300-dfbc7c293f26.png" alt="ShakaCode" height="60">
  </a>
</p>
