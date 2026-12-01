FROM node:22-slim AS web-builder

WORKDIR /app/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

FROM ruby:3.4-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
  build-essential \
  git \
  ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY Gemfile Gemfile.lock ./
RUN BUNDLER_VER=$(awk '/BUNDLED WITH/{getline; gsub(/ /, ""); print}' Gemfile.lock) \
  && (gem install bundler -v "$BUNDLER_VER" --no-document || gem install bundler --no-document) \
  && bundle config set --local without 'test' \
  && bundle install --jobs 4 --retry 3

COPY . .
COPY --from=web-builder /app/web/dist ./web/dist

# Prepare demo_repo as an isolated clean git repo with rspec installed
RUN bundle install --gemfile demo_repo/Gemfile \
  && rm -rf demo_repo/.git \
  && git -C demo_repo init -b main \
  && git -C demo_repo config user.name "Rubifix Demo" \
  && git -C demo_repo config user.email "demo@rubifix.local" \
  && git -C demo_repo add . \
  && git -C demo_repo commit -m "Initial demo_repo commit"

RUN chmod +x bin/rubifix bin/rubifix-web bin/smoke

ENV RUBIFIX_BIND=0.0.0.0
ENV PORT=10000

EXPOSE 10000

CMD ["sh", "-c", "bundle exec bin/rubifix-web --host ${RUBIFIX_BIND:-0.0.0.0} --port ${PORT:-10000}"]
