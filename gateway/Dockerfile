FROM node:26-slim AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm install

FROM node:26-slim AS builder
ARG APP_ENV
WORKDIR /app
COPY . .
COPY --from=deps /app/node_modules ./node_modules
RUN npm run build

FROM node:26-slim AS runner
WORKDIR /usr/app
ARG APP_ENV
COPY --from=builder /app/out ./
COPY package.json package-lock.json ./
RUN npm install --prod
USER node
ENV NODE_ENV="production"
CMD ["node", "start.js"]
