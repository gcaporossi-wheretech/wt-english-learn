# Build dalla radice del repo: docker build -f backend/Dockerfile -t wt-english-learn .
FROM node:22-slim AS build
WORKDIR /app/backend
# Versioni fissate in package.json (lockfile da aggiungere quando il repo si sincronizza con git)
COPY backend/package*.json ./
RUN npm install --no-audit --no-fund
COPY backend/tsconfig.json ./
COPY backend/src ./src
RUN npm run build && npm prune --omit=dev

FROM node:22-slim
ENV NODE_ENV=production PORT=8080
WORKDIR /app
COPY --from=build /app/backend/node_modules ./backend/node_modules
COPY --from=build /app/backend/dist ./backend/dist
COPY backend/package.json ./backend/
COPY prompts ./prompts
COPY schema ./schema
COPY assessment ./assessment
COPY web ./web
USER node
EXPOSE 8080
CMD ["node", "backend/dist/server.js"]
