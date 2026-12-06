# Alpine images ship without Bash, which mirrorctl is written for.
ARG BASE=alpine:3.23
FROM ${BASE}

RUN apk add -q --no-cache bash
