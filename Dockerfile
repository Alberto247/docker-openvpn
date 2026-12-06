# Original credit: https://github.com/jpetazzo/dockvpn

FROM alpine:3.24

LABEL maintainer="Kyle Manna <kyle@kylemanna.com>"

# Keep the legacy iptables backend used by existing host-network deployments.
RUN apk add --no-cache \
        bash easy-rsa google-authenticator iproute2 iptables iptables-legacy \
        libqrencode-tools openvpn openvpn-auth-pam openssl \
    && ln -s /usr/share/easy-rsa/easyrsa /usr/local/bin/easyrsa \
    && for tool in iptables ip6tables; do \
        for suffix in '' -save -restore; do \
            ln -s "/usr/sbin/$tool-legacy$suffix" "/usr/local/bin/$tool$suffix"; \
        done; \
    done

ENV OPENVPN=/etc/openvpn
ENV EASYRSA=/usr/share/easy-rsa \
    EASYRSA_CRL_DAYS=3650 \
    EASYRSA_PKI=$OPENVPN/pki

COPY bin/ /usr/local/bin/
COPY otp/openvpn /etc/pam.d/openvpn

VOLUME ["/etc/openvpn"]
EXPOSE 1194/udp
CMD ["ovpn_run"]
