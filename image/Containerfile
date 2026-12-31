FROM quay.io/fedora/fedora-bootc:45

ARG APP_NAME=actual-budget

# Install and enable ssm agent
RUN dnf install -y https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/linux_arm64/amazon-ssm-agent.rpm && dnf clean all
RUN systemctl enable amazon-ssm-agent


# Enable container userns to harden the image
COPY --chmod=644 subuid /etc/subuid
COPY --chmod=644 subgid /etc/subgid

# Mount the budget volume
COPY --chmod=644 var-lib-actual.mount /usr/lib/systemd/system/var-lib-actual.mount

# Copy over the Actual Budget quadlet
COPY --chmod=644 ${APP_NAME}.container /usr/share/containers/systemd/${APP_NAME}.container
RUN mkdir -p /usr/lib/bootc/bound-images.d && \
    ln -s /usr/share/containers/systemd/${APP_NAME}.container\
    /usr/lib/bootc/bound-images.d/${APP_NAME}.container
RUN bootc container lint
