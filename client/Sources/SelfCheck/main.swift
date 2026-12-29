import Darwin
import Foundation

suite("geometry") { geometryChecks() }
suite("drift") { driftChecks() }
await suite("frame diff") { await frameDiffChecks() }
suite("frame gate") { frameGateChecks() }
suite("elements") { elementChecks() }
suite("dsl") { dslChecks() }
suite("safety") { safetyChecks() }
suite("event plan") { eventPlanChecks() }
suite("sse") { sseChecks() }
suite("config") { configChecks() }
suite("prompt") { promptChecks() }
suite("grammar") { grammarChecks() }
suite("completion") { completionChecks() }
suite("verify") { verifyChecks() }
suite("bench") { benchChecks() }
await suite("coordinate refinement") { await coordinateRefinerChecks() }
await suite("loop") { await loopChecks() }

print("")
let code = summary()
exit(code)
