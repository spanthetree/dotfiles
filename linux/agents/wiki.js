import { execFile } from "node:child_process"
import { promisify } from "node:util"
import { homedir } from "node:os"

const run = promisify(execFile)
export const AgentWiki = async ({ directory }) => {
  const starts = new Map()
  return {
    event: async ({ event }) => {
      if (event.type === "session.deleted") starts.delete(event.properties.info.id)
    },
    "experimental.chat.system.transform": async ({ sessionID }, output) => {
      if (!sessionID) return
      try {
        if (!starts.has(sessionID)) {
          starts.set(sessionID, run(homedir() + "/.local/bin/agent-wiki", ["start", directory],
            { encoding: "utf8", timeout: 5000 }))
        }
        const { stdout } = await starts.get(sessionID)
        if (stdout.trim()) output.system.push(stdout.trim())
      } catch {
        starts.delete(sessionID)
        output.system.push("Wiki lookup failed. Run wiki of for the working directory.")
      }
    }
  }
}
