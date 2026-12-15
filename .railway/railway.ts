// Railway infrastructure as code for the motzi web service (#487).
// Heroku (now only a redirect) builds heroku-redirect/ and ignores this file.
// Preview with `railway config plan`, apply with `railway config apply`.
import { defineRailway, project, service } from "railway/iac";

// This repo manages only the web service. Postgres and every variable
// (secrets included) live in the Railway dashboard, not here: the repo is public.
export const partial = "web";

export default defineRailway(() => {
  const web = service("web", {
    // Builds from ./Dockerfile (Railway detects it).
    healthcheck: "/up",
    healthcheckTimeout: 120,
    // Replaces Heroku's release phase: migrations, Solid Queue tables, seeds.
    // A shell so the env prefix works (Dockerfile commands run in exec form).
    preDeploy: '/bin/sh -c "PG_TRANSACTION_TIMEOUT=0 exec bin/rails release"',
  });

  return project("motzi", {
    variables: { managed: false },
    resources: [web],
  });
});
