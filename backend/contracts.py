import time
from typing import Literal
from pydantic import BaseModel, ConfigDict, Field, EmailStr, field_validator


class Contract(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False, strict=True)


class Login(Contract):
    email: EmailStr = Field(max_length=254)
    password: str = Field(min_length=10, max_length=128)


class Registration(Login):
    source: Literal["sim", "test", "watch"] = "sim"
    consent: bool


class Device(Contract):
    id: str = Field(pattern=r"^[a-zA-Z0-9_-]{8,64}$")
    label: str = Field(min_length=1, max_length=48)


class Packet(Contract):
    v: int = Field(ge=1, le=1)
    id: str = Field(pattern=r"^[0-9a-f]{16}$")
    ts: int = Field(ge=1577836800)
    source: Literal["sim", "test", "watch"]
    quality: float = Field(ge=0, le=1)
    sleep: str | None = Field(None, pattern=r"^[A-Za-z0-9_-]{1,32}$")
    hr: float | None = Field(None, ge=1, le=300)
    spo2: float | None = Field(None, ge=0, le=100)
    hrv: float | None = Field(None, ge=0, le=2000)
    skin: float | None = Field(None, ge=-10, le=60)
    movement: int | None = Field(None, ge=0, le=1)
    breathing: float | None = Field(None, ge=0, le=100)
    snoring: int | None = Field(None, ge=0, le=1)

    @field_validator("ts")
    @classmethod
    def valid_time(cls, v):
        if v > time.time() + 300:
            raise ValueError("Watch clock ahead")
        return v


class Batch(Contract):
    packets: list[Packet] = Field(min_length=1, max_length=100)
