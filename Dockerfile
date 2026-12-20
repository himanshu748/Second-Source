# Second-Source live demo image (InterSystems Developer Cloud or any container host).
# One container: SCO Community Edition with Second-Source installed at start-up and the
# console on port 52773 (IRIS web server on 52774). The local edition still uses compose.yaml and install.py.
FROM containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3

USER root
COPY --chown=irisowner:irisowner . /secondsource
RUN mkdir -p /secondsource/devcloud/bin \
 && cp /secondsource/devcloud/docker /secondsource/devcloud/bin/docker \
 && chmod +x /secondsource/devcloud/bin/docker /secondsource/devcloud/start.sh \
 && rm -f /secondsource/.env \
 && chown -R irisowner:irisowner /secondsource

USER irisowner
# Size IRIS for a small container (about 1 GB): fixed 256 MB global buffers instead of 25% of the host,
# and move its web server to 52774 so the console can answer on the public port 52773.
RUN iris start IRIS quietly \
 && iris merge IRIS /secondsource/devcloud/memory.cpf \
 && iris stop IRIS quietly

ENV PORT=52773
EXPOSE 52773
ENTRYPOINT ["/tini", "--", "/secondsource/devcloud/start.sh"]
