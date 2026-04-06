/**
 * Global logger — same pattern as backend/logging.py.
 *
 * Simple console wrapper with level prefixes. Swap implementation
 * for structured logging later if needed.
 */

type LogFn = (msg: string, ...args: unknown[]) => void

export interface Logger {
  info: LogFn
  warn: LogFn
  error: LogFn
  debug: LogFn
}

function makeLogger(namespace: string): Logger {
  const fmt = (level: string, msg: string) =>
    `${new Date().toLocaleTimeString()} ${level} ${namespace}: ${msg}`

  return {
    info: (msg, ...args) => console.log(fmt("INFO", msg), ...args),
    warn: (msg, ...args) => console.warn(fmt("WARN", msg), ...args),
    error: (msg, ...args) => console.error(fmt("ERROR", msg), ...args),
    debug: (msg, ...args) => console.debug(fmt("DEBUG", msg), ...args),
  }
}

export const logger = makeLogger("runtime")
