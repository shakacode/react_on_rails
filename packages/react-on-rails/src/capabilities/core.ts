import type { ReactElement } from 'react';
import type {
  RegisteredComponent,
  RenderReturnType,
  RegisteredComponentValue,
  AuthenticityHeaders,
  Store,
  StoreGenerator,
  ReactOnRailsOptions,
  ReactOnRailsInternal,
} from '../types/index.ts';
import * as Authenticity from '../Authenticity.ts';
import reactHydrateOrRender from '../reactHydrateOrRender.ts';
import createReactOutput from '../createReactOutput.ts';
import componentRegistrationMetric from '../componentRegistrationMetric.ts';
import {
  buildRootErrorCallbackOptions,
  getRootErrorHandlers,
  resetRootErrorHandlers,
  setRootErrorHandlers,
} from '../rootErrorHandlers.ts';

const DEFAULT_OPTIONS = {
  traceTurbolinks: false,
  turbo: false,
  debugMode: false,
  logComponentRegistration: false,
};

type RegisteredComponentEntry = RegisteredComponent<RegisteredComponentValue>;

export interface Registries {
  ComponentRegistry: {
    register: (components: Record<string, RegisteredComponentValue>) => void;
    get: (name: string) => RegisteredComponentEntry;
    components: () => Map<string, RegisteredComponentEntry>;
  };
  StoreRegistry: {
    register: (storeGenerators: Record<string, StoreGenerator>) => void;
    getStore: (name: string, throwIfMissing?: boolean) => Store | undefined;
    getStoreGenerator: (name: string) => StoreGenerator;
    setStore: (name: string, store: Store) => void;
    clearHydratedStores: () => void;
    clearStoreGenerators: () => void;
    storeGenerators: () => Map<string, StoreGenerator>;
    stores: () => Map<string, Store>;
  };
}

function serverOnly(name: string) {
  return (): never => {
    throw new Error(`${name} is not available in the client bundle. Import "react-on-rails" server-side.`);
  };
}

function proOnly(name: string) {
  return (): never => {
    throw new Error(`${name} requires the react-on-rails-pro package.`);
  };
}

export function unsupportedMethods() {
  return {
    serverRenderReactComponent: serverOnly('serverRenderReactComponent'),
    handleError: serverOnly('handleError'),
    prepareRenderResult: serverOnly('prepareRenderResult'),
    getOrWaitForComponent: proOnly('getOrWaitForComponent'),
    getOrWaitForStore: proOnly('getOrWaitForStore'),
    getOrWaitForStoreGenerator: proOnly('getOrWaitForStoreGenerator'),
    reactOnRailsStoreLoaded: proOnly('reactOnRailsStoreLoaded'),
    isServerStreamingSupported: proOnly('isServerStreamingSupported'),
    streamServerRenderedReactComponent: proOnly('streamServerRenderedReactComponent'),
    serverRenderRSCReactComponent: proOnly('serverRenderRSCReactComponent'),
    addAsyncPropsCapabilityToComponentProps: proOnly('addAsyncPropsCapabilityToComponentProps'),
    getOrCreateAsyncPropsManager: proOnly('getOrCreateAsyncPropsManager'),
  };
}

/**
 * Creates the core capability containing all base ReactOnRails methods.
 * These are the methods that exist in every bundle variant (client, full, node, RSC).
 */
export function createCoreCapability(registries: Registries) {
  const { ComponentRegistry, StoreRegistry } = registries;

  return {
    options: {} as Partial<ReactOnRailsOptions>,
    isRSCBundle: false,

    // ===================================================================
    // STABLE METHOD IMPLEMENTATIONS - Core package implementations
    // ===================================================================

    authenticityToken(): string | null {
      return Authenticity.authenticityToken();
    },

    authenticityHeaders(otherHeaders: Record<string, string> = {}): AuthenticityHeaders {
      return Authenticity.authenticityHeaders(otherHeaders);
    },

    reactHydrateOrRender(domNode: Element, reactElement: ReactElement, hydrate: boolean): RenderReturnType {
      // The component name is unknown on this low-level path; the dom id still ties errors to a mount.
      const rootErrorCallbackOptions = buildRootErrorCallbackOptions(
        { domNodeId: domNode.id || undefined },
        hydrate,
      );
      return reactHydrateOrRender(domNode, reactElement, hydrate, rootErrorCallbackOptions);
    },

    setOptions(newOptions: Partial<ReactOnRailsOptions>): void {
      const { traceTurbolinks, turbo, debugMode, logComponentRegistration, rootErrorHandlers, ...rest } =
        newOptions;

      if (typeof traceTurbolinks !== 'undefined') {
        this.options.traceTurbolinks = traceTurbolinks;
      }

      if (typeof turbo !== 'undefined') {
        this.options.turbo = turbo;
      }

      if (typeof debugMode !== 'undefined') {
        this.options.debugMode = debugMode;
        if (debugMode) {
          console.log('[ReactOnRails] Debug mode enabled');
        }
      }

      if (typeof logComponentRegistration !== 'undefined') {
        this.options.logComponentRegistration = logComponentRegistration;
        if (logComponentRegistration) {
          console.log('[ReactOnRails] Component registration logging enabled');
        }
      }

      if (Object.prototype.hasOwnProperty.call(newOptions, 'rootErrorHandlers')) {
        // Validates and merges the handlers per key (partial updates keep previously registered
        // callbacks); warns when the React runtime cannot support them. Store the merged result so
        // `option('rootErrorHandlers')` reflects the effective registration.
        if (typeof rootErrorHandlers === 'undefined') {
          resetRootErrorHandlers();
          this.options.rootErrorHandlers = undefined;
        } else {
          setRootErrorHandlers(rootErrorHandlers);
          this.options.rootErrorHandlers = getRootErrorHandlers();
        }
      }

      if (Object.keys(rest).length > 0) {
        throw new Error(`Invalid options passed to ReactOnRails.options: ${JSON.stringify(rest)}`);
      }
    },

    option<K extends keyof ReactOnRailsOptions>(key: K): ReactOnRailsOptions[K] {
      return this.options[key];
    },

    // Browsers have no server console history. Keep both synchronous methods
    // for compatibility; the server entries supply the replay implementation.
    buildConsoleReplay(): string {
      return '';
    },

    getConsoleReplayScript(): string {
      return '';
    },

    resetOptions(): void {
      this.options = { ...DEFAULT_OPTIONS };
      resetRootErrorHandlers();
    },

    // ===================================================================
    // REGISTRY METHOD IMPLEMENTATIONS - Using provided registries
    // ===================================================================

    register(components: Record<string, RegisteredComponentValue>): void {
      if (this.options.debugMode || this.options.logComponentRegistration) {
        // Use performance.now() if available, otherwise fallback to Date.now()
        const perf = typeof performance !== 'undefined' ? performance : { now: () => Date.now() };
        const startTime = perf.now();
        const componentNames = Object.keys(components);
        console.log(
          `[ReactOnRails] Registering ${componentNames.length} component(s): ${componentNames.join(', ')}`,
        );

        ComponentRegistry.register(components);

        const endTime = perf.now();
        console.log(
          `[ReactOnRails] Component registration completed in ${(endTime - startTime).toFixed(2)}ms`,
        );

        // Log individual component details if in full debug mode
        if (this.options.debugMode) {
          componentNames.forEach((name) => {
            const component = components[name];
            const registrationMetric = componentRegistrationMetric(component);
            console.log(
              `[ReactOnRails] ✅ Registered: ${name} (${registrationMetric.value} ${registrationMetric.label})`,
            );
          });
        }
      } else {
        ComponentRegistry.register(components);
      }
    },

    registerStore(stores: Record<string, StoreGenerator>): void {
      this.registerStoreGenerators(stores);
    },

    registerStoreGenerators(storeGenerators: Record<string, StoreGenerator>): void {
      if (!storeGenerators) {
        throw new Error(
          'Called ReactOnRails.registerStoreGenerators with a null or undefined, rather than ' +
            'an Object with keys being the store names and the values are the store generators.',
        );
      }
      StoreRegistry.register(storeGenerators);
    },

    getStore(name: string, throwIfMissing = true): Store | undefined {
      return StoreRegistry.getStore(name, throwIfMissing);
    },

    getStoreGenerator(name: string): StoreGenerator {
      return StoreRegistry.getStoreGenerator(name);
    },

    setStore(name: string, store: Store): void {
      StoreRegistry.setStore(name, store);
    },

    clearHydratedStores(): void {
      StoreRegistry.clearHydratedStores();
    },

    clearStoreGenerators(): void {
      StoreRegistry.clearStoreGenerators();
    },

    getComponent(name: string): RegisteredComponentEntry {
      return ComponentRegistry.get(name);
    },

    registeredComponents(): Map<string, RegisteredComponentEntry> {
      return ComponentRegistry.components();
    },

    storeGenerators(): Map<string, StoreGenerator> {
      return StoreRegistry.storeGenerators();
    },

    stores(): Map<string, Store> {
      return StoreRegistry.stores();
    },

    render(
      name: string,
      props: Record<string, unknown>,
      domNodeId: string,
      hydrate: boolean,
    ): RenderReturnType {
      const componentObj = ComponentRegistry.get(name);
      const reactElement = createReactOutput({ componentObj, props, domNodeId });

      return reactHydrateOrRender(
        document.getElementById(domNodeId) as Element,
        reactElement as ReactElement,
        hydrate,
        buildRootErrorCallbackOptions(
          { componentName: name || undefined, domNodeId: domNodeId || undefined },
          hydrate,
        ),
      );
    },

    ...(process.env.NODE_ENV !== 'production' && unsupportedMethods()),
  };
}

// Only the methods available in production belong in the client declarations.
export type ClientReactOnRails<T = ReactOnRailsInternal> = Omit<
  T,
  keyof ReturnType<typeof unsupportedMethods>
>;

// A server entry can extend a singleton first initialized by /client. Fill only
// missing methods so a later import cannot replace streaming or RSC implementations.
export function withServerDefaults(reactOnRails: ReactOnRailsInternal): ReactOnRailsInternal {
  for (const [name, method] of Object.entries(unsupportedMethods())) {
    if (!(name in reactOnRails)) Reflect.set(reactOnRails, name, method);
  }
  return reactOnRails;
}
