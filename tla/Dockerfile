# CI image for the TLA+ model checks (.forgejo/workflows/ci.yml job tla): make tla-check,
# and make tla-system, which needs sam (sam system-info, sam validate system --tla-result).
# So: the prolog-utilities image (gplc, the pl_toolbox and pl_regexp libraries in
# /home/user/lib/gprolog, node for the workflow actions) plus Java and git LFS, and
# openssh-client: ssh-keygen signs and verifies the observation commits (issue #18,
# tests/test_publish.pl).
# The TLC jar is not in the image: it comes from git LFS (ext/tla2tools.jar).
# Built per architecture and combined into one multi-arch tag: see ci-image.sh.
FROM ghcr.io/codiepp/prolog-utilities:latest

USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates git git-lfs openssh-client default-jre-headless \
 && git lfs install --system \
 && rm -rf /var/lib/apt/lists/*
USER user
