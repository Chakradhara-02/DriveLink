import ipaddress
from dataclasses import dataclass

LOOPBACK = "127.0.0.1"
DISCOVERY_PORT = 48102
PRIVATE_NETWORKS = tuple(map(ipaddress.IPv4Network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))


def private_ipv4(value: str) -> bool:
    try:
        address = ipaddress.IPv4Address(value)
    except ValueError:
        return False
    return any(address in network for network in PRIVATE_NETWORKS)


@dataclass(frozen=True, slots=True)
class ListenerConfig:
    tcp_port: int = 48100
    udp_port: int = 48101
    allow_lan: bool = False
    input_timeout: float = 1.5
    lan_address: str | None = None
    discovery_port: int = DISCOVERY_PORT

    def __post_init__(self) -> None:
        for port in (self.tcp_port, self.udp_port, self.discovery_port):
            if type(port) is not int or not 0 <= port <= 65535:
                raise ValueError("Ports must be integers between 0 and 65535")
        if not 0 < self.input_timeout <= 30:
            raise ValueError("Input timeout must be between 0 and 30 seconds")
        if self.allow_lan and (self.lan_address is None or not private_ipv4(self.lan_address)):
            raise ValueError("LAN mode requires the PC's private IPv4 address")
        if self.udp_port and self.udp_port == self.discovery_port:
            raise ValueError("Input UDP and discovery UDP ports must differ")

    @property
    def host(self) -> str:
        return self.lan_address if self.allow_lan and self.lan_address else LOOPBACK

    def accepts(self, address: str) -> bool:
        return private_ipv4(address) if self.allow_lan else address == LOOPBACK
