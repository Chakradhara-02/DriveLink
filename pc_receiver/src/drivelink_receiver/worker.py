import asyncio
import logging
from threading import Event, Thread

from .configuration import ListenerConfig
from .network import Receiver
from .pairing import settings_directory
from .virtual_joystick import BackendError, ControllerBackend

logger = logging.getLogger(__name__)


class ReceiverWorker:
    """Own the GUI server's worker thread without depending on Qt."""

    def __init__(self, config: ListenerConfig, joystick: ControllerBackend | None = None) -> None:
        self.receiver = Receiver(config, joystick=joystick, settings=settings_directory())
        self.error: str | None = None
        self._stop = Event()
        self._thread = Thread(target=self._run, name="DriveLink networking")

    @property
    def alive(self) -> bool:
        return self._thread.is_alive()

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def join(self, timeout: float | None = None) -> None:
        self._thread.join(timeout)

    def _run(self) -> None:
        try:
            asyncio.run(self.receiver.run(self._stop))
        except OSError as error:
            self.error = str(error)
            logger.error("Could not start or run the receiver: %s", error)
        except BackendError as error:
            self.error = str(error)
            logger.error("%s", error)
        except Exception as error:
            self.error = str(error)
            logger.exception("Receiver stopped after an unexpected error")
        else:
            logger.info("Receiver stopped")
