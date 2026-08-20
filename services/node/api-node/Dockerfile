# Pin specific version for stability
# Use slim for reduced image size
FROM node:24.8-bullseye-slim AS base

# Set NODE_ENV
ENV NODE_ENV=production

# Specify working directory other than /
WORKDIR /usr/src/app

# Copy only files required to install
# dependencies (better layer caching)
COPY package*.json ./

# Install only production dependencies
# Use cache mount to speed up install of existing dependencies
RUN --mount=type=cache,target=/usr/src/app/.npm \
  npm set cache /usr/src/app/.npm && \
  npm ci --only=production

# Use non-root user
# Use --chown on COPY commands to set file permissions
USER node

# Copy the healthcheck script
COPY --chown=node:node ./healthcheck/ ./healthcheck/

# Copy Knex migration files and config (needed for migration runs from this image)
COPY --chown=node:node ./knexfile.js ./
COPY --chown=node:node ./migrations/ ./migrations/

# Copy remaining source code AFTER installing dependencies.
# Again, copy only the necessary files
COPY --chown=node:node ./src/ ./src/

# Indicate expected port
EXPOSE 3000

# Docker HEALTHCHECK — runs healthcheck.js inside the container.
# The ALB and CodeDeploy ValidateService hook use /ping directly,
# but this ensures Docker itself reports container health, which is
# visible via `docker ps` and used by the container orchestration layer.
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD node healthcheck/healthcheck.js

CMD [ "node", "src/index.js" ]