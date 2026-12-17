"""Manage ffmpeg streamer."""

from typing import cast, Tuple
import asyncio
import logging
import os
import signal


from .constants import (TOPICS, APP_CONTEXT)
from .publish_subsrcibe import Hub, Subscription
from .messages import (MsgStreamerStart,
                       MsgRecording,
                       is_message_type,
                       message_create)
from .helpers import cancel_and_wait
from dataclasses import (dataclass, field, fields, asdict)
from asyncio.subprocess import Process
# ------------------------------------------------------------------
# StreamManager


@dataclass
class StreamManager:
    """Manage runner_task and streamer_proc"""

    name: str | None = None           # Name for the manager
    task: asyncio.Task | None = None  # Task managing os-process 'proc'
    proc: Process | None = None       # Os-process running within 'runner_task'

    def init(self, name):
        """Config name, reset"""
        self.name = name
        self.task = None
        self.proc = None

    async def run(self, params) -> int | None:
        """Start sub-process with params, wait for its returns.

        Details
            ----
            #Create_Process_with_create_subprocess_shell
        Ref: https://superfastpython.com/asyncio-subprocess/

        """
        # runner_proc = await asyncio.create_subprocess_shell(
        #     script)
        logger.info("create_subprocess: param='%s'",
                    ' '.join([str(p) for p in params]))
        self.proc = await asyncio.create_subprocess_exec(
            *params,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            # https://stackoverflow.com/questions/32222681/how-to-kill-a-process-group-using-python-subprocess
            preexec_fn=os.setsid
        )
        # self.proc = await asyncio.create_subprocess_exec(
        #     APP_CONTEXT.STREAMER_SCRIPT,
        #     "--mono",
        #     "--file", url,
        #     "--gain", "1",
        #     cmd,
        #     stdout=asyncio.subprocess.PIPE,
        #     stderr=asyncio.subprocess.PIPE,
        #     # https://stackoverflow.com/questions/32222681/how-to-kill-a-process-group-using-python-subprocess
        #     preexec_fn=os.setsid
        # )
        logger.info(
            "_streamer_runner: call 'await self.proc.wait', self.proc: %s", self.proc)
        await self.proc.wait()
        # stdout, stderr = await runner_proc.communicate()
        # logger.info("_streamer_runner  communicate return runner_proc: %s  %s %s",
        #             runner_proc, stdout, stderr)
        # await runner_proc.wait()
        try:
            istat = self.proc.returncode
        except Exception as e:
            istat = -1
            logger.info("Exception on proc.returncode: e='%s'", e)

        logger.info(
            "_streamer_runner:  params: %s, self.proc.returncode: %s", params, istat)
        return istat

    async def stop_proc(self):
        """Stops streamer proc created in _streamer_run.

        Can be called even if no stream running.

        """
        logger.debug("StreamManager.stop begings name: %s", self.name)
        if self.proc is not None:
            logger.info(
                "Stopping streamer streamer proc %s (and its childs)",
                self.proc)

            # runner_proc.send_signal(signal.SIGTERM)
            # https://stackoverflow.com/questions/32222681/how-to-kill-a-process-group-using-python-subprocess
            # get process group and kill processes
            try:

                logger.debug("Locate process group for pid %s", self.proc.pid)
                pgrp = os.getpgid(self.proc.pid)
                logger.debug("Find process group pgrp: %s", pgrp)
                os.killpg(pgrp, signal.SIGTERM)

            except ProcessLookupError as e:
                logging.warning(
                    f"Error '{e}' in 'os.getpgid(self.proc.pid)' {self.proc} ")

            # propably 'self.proc' already terminated?
            try:
                logger.debug(
                    "_streamer_stop: before proc.terminate() self.proc='%s'",
                    self.proc)
                self.proc.terminate()
            except ProcessLookupError as e:
                logging.warning(
                    f"Error '{e}' in 'proc.terminate' {self.proc} ")
            finally:
                self.proc = None

    async def stop_task(self):
        """Stops streamer task created in _streamer_run.

        Can be called even if no stream running.

        """
        logger.debug("StreamManager.stop begings name: %s", self.name)

        # Then cancel the asyncio task
        task = self.task
        self.task = None
        if task is not None and not task.done():
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass

    async def stop(self):
        await self.stop_proc()
        await self.stop_task()

    @property
    def is_streaming(self) -> Tuple[str, bool]:
        """Return string and boolean for streaming status"""
        running = False
        if self.task is None:
            status_string = f"{self.name} - not started"
        elif self.proc is None:
            status_string = f"{self.name} - no proc"
        else:
            if (not self.task.cancelled() and
                not self.task.cancelling() and
                    not self.task.done()):
                running = True
            status_string = (f"{self.name} status:" +
                             f" cancelled?={self.task.cancelled()}" +
                             f" cancelling?={self.task.cancelling()}" +
                             f" done?={self.task.done()}")
        logger.debug(
            "streamer %s: - status_string= %s -> running=%s",
            self.name, status_string, running)
        return status_string, running


@dataclass
class RecordingManager(StreamManager):

    async def stop(self):
        await super().stop()

    @property
    def is_streamig(self) -> Tuple[str, bool]:
        return super().is_streaming


# Global singleton
stream_manager: StreamManager = StreamManager()
recording_manager: RecordingManager = RecordingManager()

# ------------------------------------------------------------------
# Module state

logger = logging.getLogger(__name__)

# ------------------------------------------------------------------
# Module actions managing asyncio task and os-process


async def _streamer_start(msg: MsgStreamerStart):
    """Start streamer with CLI -parameters from MsgStreamerStart.

    Parameters:
    :msg.stream_type: 'stream' or 'chirp' (command for STREAMER_SCRIPT)

    :msg.url: to stream (for network)

    """
    # Dispatch cli command 'jrr_stream.sh options* cmd'
    #
    mapper = {
        TOPICS.STREAMER_MESSAGES.STREAM_TYPE_NETWORK: [
            APP_CONTEXT.STREAMER_SCRIPT,
            "--file",  msg.url,
            "stream",
        ],
        TOPICS.STREAMER_MESSAGES.STREAM_TYPE_CHIRP: [
            APP_CONTEXT.STREAMER_SCRIPT,
            "--start-freq", f"{msg.start_freq}",
            "--end-freq", f"{msg.end_freq}",
            "--duration", f"{msg.duration}",
            "chirp"
        ]
    }

    params = mapper[msg.stream_type]

    # Create task -which allows coro to return
    stream_manager.task = asyncio.create_task(
        stream_manager.run(params=params))


async def _recording_start(msg: MsgRecording):
    """Start recording with CLI -parameters from MsgRecording.

    Parameters:

    """
    # Dispatch cli command 'jrr_stream.sh options* cmd'
    #
    params = [
        APP_CONTEXT.STREAMER_SCRIPT,
        "record",
    ]

    # Create task -which allows coro to return
    recording_manager.task = asyncio.create_task(
        recording_manager.run(params=params))

    staus_str, recording = recording_manager.is_streamig
    logger.info(("_recording_start: task created with params='%s' "
                 ", status_str=%s"
                 ", recording=%s"),
                params, staus_str, recording)


def _send_status(hub: Hub):
    """Send STREAMER_STATUS_REPLY (running, recording) to
    TOPICS.CONTROL."""
    # STATUS_QUERY
    status_string, running = stream_manager.is_streaming
    status_string_rec, recording = recording_manager.is_streamig
    status_reply = message_create(
        d={"status_str": status_string,
           "running": running,
           "recording": recording,
           },
        message_type=TOPICS.CONTROL_MESSAGES.STREAMER_STATUS_REPLY
    )
    logger.debug(("streamer_coro: status reply='%s'"
                  ", status_string_rec=%s"),
                 status_reply, status_string_rec)
    hub.publish(topic=TOPICS.CONTROL, message=status_reply)


# ------------------------------------------------------------------
# Corourintine listening on topic

async def streamer_coro(
        name: str,
        hub: Hub,
        topic: str,
):
    """Listen on 'topic' and manage os-process for audio streaming.

    Details
    ----
    Accepts messages:
    - STREAM_START
    - STREAM_STOP
    - STATUS_QUERY : -> publish on TOPICS.CONTROL
    - EXIT

    Parameters
    ----
    :name: just a string to identify coro

    :hub: publish/subscribe patter data manager

    :topic: for receiving messages

    Return
    -----

    String informing on exit

    """
    logger.info("streamer_coro '%s' has decided to subscribe now!", name)
    stream_manager.init(name)
    recording_manager.init(name + "-rec")

    with Subscription(hub, topic=topic) as queue:
        msg = ""
        try:
            while msg not in [TOPICS.COMMON_MESSAGES.EXIT]:
                msg = await queue.get()

                logger.debug("streamer_coro: %s got msg: '%s'", name, msg)

                if is_message_type(msg, TOPICS.STREAMER_MESSAGES.START):
                    # Maybe stop existing stream & recording processes
                    # _, running = stream_manager.is_streaming
                    running = stream_manager.proc is not None
                    await stream_manager.stop()
                    await recording_manager.stop()

                    if running:
                        # short sleep befero starting new stream
                        logger.info(
                            "start: it was running='%s' - sleep 2", running)
                        await asyncio.sleep(1)

                    # START - streaming
                    msg_start = cast(MsgStreamerStart, msg)
                    logger.info(
                        "streamer_coro: start streaming from url '%s'", msg_start)
                    await _streamer_start(msg=msg_start)
                elif is_message_type(msg, TOPICS.STREAMER_MESSAGES.RECORDING):
                    msg_recording = cast(MsgRecording, msg)
                    logger.info("recording: msg_recording='%s'", msg_recording)
                    if msg_recording.rec_start:
                        # start recording
                        await _recording_start(msg=msg_recording)
                    else:
                        # stop recording
                        await recording_manager.stop()
                    # Send message for coro status
                    _send_status(hub=hub)

                elif is_message_type(msg, TOPICS.STREAMER_MESSAGES.STATUS_QUERY):
                    # Query periodically
                    _send_status(hub=hub)
                elif is_message_type(msg, TOPICS.COMMON_MESSAGES.EXIT):
                    # EXIT - rememeber to stop child processes!
                    await stream_manager.stop()
                    await recording_manager.stop()
                    break
                elif is_message_type(msg, TOPICS.STREAMER_MESSAGES.STOP):
                    # STOP
                    logger.info("streamer_coro: %s message stop on msg: '%s'",
                                name, msg)
                    # Rememeber to stop child processes!
                    await stream_manager.stop()
                    await recording_manager.stop()
                    logger.debug("await _streamer_stop - done")
                    # Send signal to the running process
                else:
                    logger.warning("%s: unknown message '%s':%s",
                                   name, msg, type(msg))
        except* Exception as exs:
            for e in exs.exceptions:
                logger.error(f"streamer_coro: {e}")
                logger.exception(e)

    exit_msg = f"streamer_coro '{name}' is exiting on '{msg=}'"
    logger.info("'%s' exit_msg: '%s'", name, exit_msg)
    return exit_msg
