import buildConsoleReplay, { consoleReplay } from '../buildConsoleReplay.ts';

export default {
  buildConsoleReplay(): string {
    return buildConsoleReplay();
  },

  getConsoleReplayScript(): string {
    return consoleReplay();
  },
};
