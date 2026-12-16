FROM node:22-alpine
WORKDIR /site
COPY server.mjs index.html preview.html ./
USER node
ENV HOST=0.0.0.0
EXPOSE 8787
CMD ["node","server.mjs"]
