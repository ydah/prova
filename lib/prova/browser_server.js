const fs = require("node:fs")
const [browser, options] = process.argv.slice(2)

async function start() {
  const playwright = require(require.resolve("playwright", { paths: [process.cwd()] }))
  const server = await playwright[browser].launchServer({
    ...JSON.parse(options), host: "127.0.0.1", port: 0
  })

  // Descriptor 3 holds the Ruby lock. Unlinking this exact file stops only its owner.
  const timer = setInterval(() => {
    if (fs.fstatSync(3).nlink === 0) {
      clearInterval(timer)
      server.close()
    }
  }, 100)
  server.on("close", () => clearInterval(timer))
  process.stdout.end(JSON.stringify({ endpoint: server.wsEndpoint() }) + "\n")
}

start().catch(error => {
  process.stdout.end(JSON.stringify({ error: error.message }) + "\n")
  process.exitCode = 1
})
