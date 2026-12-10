# Production runs on Railway (Dockerfile + .railway/railway.ts), not this file.
# It is only for the retired Heroku app `motzibread`, which still needs one web
# dyno to answer old motzibread.herokuapp.com links: MOVED_TO=motzibread.com
# makes it redirect every request (lib/moved_to_redirect.rb). No release phase
# (its database is frozen) and no worker (jobs run on Railway).
web: bundle exec puma -p ${PORT:-3000} -e ${RACK_ENV:-development}
