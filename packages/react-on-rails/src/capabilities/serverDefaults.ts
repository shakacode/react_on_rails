import buildConsoleReplay, { consoleReplay } from '../buildConsoleReplay.ts';
import type { ReactOnRailsInternal } from '../types/index.ts';

const serverConsoleReplay = {
  buildConsoleReplay(): string {
    return buildConsoleReplay();
  },

  getConsoleReplayScript(): string {
    return consoleReplay();
  },
};

// The singleton can come from /client, even after development reloads reset
// the module cache. Restore replay without replacing streaming or RSC methods.
export default function withServerDefaults(reactOnRails: ReactOnRailsInternal): ReactOnRailsInternal {
  return Object.assign(reactOnRails, serverConsoleReplay);
}
