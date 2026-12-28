import fs from "node:fs";
import path from "node:path";

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`required environment variable is empty: ${name}`);
  return value;
}

function readSecret(name) {
  const value = fs.readFileSync(required(name), "utf8").replace(/[\r\n]+$/u, "");
  if (!value) throw new Error(`secret file is empty: ${name}`);
  return value;
}

const allowedUsers = required("UI_ALLOWED_USERS")
  .split(",")
  .map((user) => user.trim().toLowerCase());
if (allowedUsers.some((user) => !/^[A-Za-z0-9@._+-]+$/u.test(user))) {
  throw new Error("UI_ALLOWED_USERS contains an invalid user name");
}

const home = process.env.OPENCLAW_HOME || required("HOME");
const configDir = path.join(home, ".openclaw");
const configPath = path.join(configDir, "openclaw.json");
fs.mkdirSync(configDir, { recursive: true, mode: 0o700 });

let config = {};
try {
  config = JSON.parse(fs.readFileSync(configPath, "utf8"));
} catch (error) {
  if (error.code !== "ENOENT") throw error;
}

config.gateway ??= {};
config.gateway.trustedProxies = ["127.0.0.1/32", "::1/128"];
config.gateway.controlUi = {
  ...(config.gateway.controlUi || {}),
  allowedOrigins: [required("UI_EXTERNAL_ORIGIN")],
};
config.gateway.auth = {
  mode: "trusted-proxy",
  password: readSecret("UI_GATEWAY_PASSWORD_FILE"),
  trustedProxy: {
    userHeader: "x-forwarded-email",
    allowUsers: allowedUsers,
    allowLoopback: true,
    deviceAutoApprove: {
      enabled: true,
      scopes: ["operator.read", "operator.write"],
    },
  },
};

const temporaryPath = `${configPath}.tmp.${process.pid}`;
fs.rmSync(temporaryPath, { force: true });
const temporaryFile = fs.openSync(temporaryPath, "wx", 0o600);
try {
  fs.writeFileSync(temporaryFile, `${JSON.stringify(config, null, 2)}\n`);
  fs.fsyncSync(temporaryFile);
} finally {
  fs.closeSync(temporaryFile);
}
fs.renameSync(temporaryPath, configPath);
fs.chmodSync(configPath, 0o600);
