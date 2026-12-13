// Synthetic bench peripheral only. No sensor input, user data or clinical estimates.
#include <Arduino.h>
#include <NimBLEDevice.h>
#include <Preferences.h>

constexpr char SERVICE[] = "c0400000-bb53-41af-835a-50028bff4010";
constexpr char DATA[] = "c0400001-bb53-41af-835a-50028bff4010";
constexpr char ACK[] = "c0400002-bb53-41af-835a-50028bff4010";
constexpr char ID[] = "c0400003-bb53-41af-835a-50028bff4010";

Preferences prefs;
NimBLECharacteristic *dataChar;
char serialId[21];
uint32_t passkey;
volatile bool subscribed=false, secureLink=false;
QueueHandle_t commands;
struct Command { bool clock; char text[17]; };

class ServerEvents : public NimBLEServerCallbacks {
    void onConnect(NimBLEServer*) override { Serial.println("TEST connected. Pair using serial passkey."); }
    void onDisconnect(NimBLEServer*) override {
        secureLink=false;
        subscribed=false;
        Serial.println("TEST disconnected, retaining pending packets");
        NimBLEDevice::startAdvertising();
    }
    void onAuthenticationComplete(ble_gap_conn_desc* desc) override {
        secureLink=desc->sec_state.encrypted && desc->sec_state.authenticated && desc->sec_state.bonded;
        if (!secureLink) NimBLEDevice::getServer()->disconnect(desc->conn_handle);
        else Serial.println("TEST authenticated bond");
    }
};

class Events : public NimBLECharacteristicCallbacks {
    void onSubscribe(NimBLECharacteristic*,ble_gap_conn_desc*,uint16_t value) override {
        subscribed=(value & 1)!=0;
    }
    void onWrite(NimBLECharacteristic *c) override {
        auto v=c->getValue();
        Command cmd{};
        cmd.clock=c->getUUID()==NimBLEUUID(ID);
        if(cmd.clock) c->setValue(serialId);
        if(v.size()!=(cmd.clock?10:16))return;
        for(char ch:v) if(!(ch>='0' && ch<='9') && (cmd.clock || ch<'a' || ch>'f'))return;
        memcpy(cmd.text,v.data(),v.size());
        xQueueSend(commands,&cmd,0);
    }
};
ServerEvents serverEvents;
Events events;

struct Packet { uint64_t seq; uint32_t ts; };
constexpr size_t CAP=120;
Packet backlog[CAP];
size_t head=0, count=0;
uint64_t nextId;
uint32_t baseUtc=0, baseMillis=0, sampleDue=0, retryDue=0;
unsigned attempts=0, sent=0, acked=0;
bool wasReady=false, skipAck=false, paused=false;

void setup(){
    Serial.begin(115200);
    delay(1500);
    commands=xQueueCreate(8,sizeof(Command));
    if(!prefs.begin("atlas-test",false)) abort();
    uint64_t identity=prefs.getULong64("identity",0);
    if(!identity){
        esp_fill_random(&identity,sizeof(identity));
        if(!prefs.putULong64("identity",identity))abort();
    }
    snprintf(serialId,sizeof(serialId),"test_%015llx",identity & 0xfffffffffffffffULL);
    nextId=prefs.getULong64("next",1);
    NimBLEDevice::init("Pulse Atlas TEST");
    passkey=100000+esp_random()%900000;
    NimBLEDevice::setSecurityAuth(true,true,true);
    NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);
    NimBLEDevice::setSecurityPasskey(passkey);
    auto server=NimBLEDevice::createServer();
    server->setCallbacks(&serverEvents,false);
    auto svc=server->createService(SERVICE);
    dataChar=svc->createCharacteristic(DATA,NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::READ_AUTHEN | NIMBLE_PROPERTY::READ_ENC);
    auto ack=svc->createCharacteristic(ACK,NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_AUTHEN | NIMBLE_PROPERTY::WRITE_ENC);
    auto identityChar=svc->createCharacteristic(ID,NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::READ_AUTHEN | NIMBLE_PROPERTY::READ_ENC |
        NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_AUTHEN | NIMBLE_PROPERTY::WRITE_ENC);
    identityChar->setValue(serialId);
    for(auto c:{dataChar,ack,identityChar}) c->setCallbacks(&events);
    svc->start();
    auto adv=NimBLEDevice::getAdvertising();
    adv->addServiceUUID(SERVICE);
    adv->setScanResponse(true);
    adv->start();
    Serial.printf("Pulse Atlas TEST %s  pairing code %06u\n",serialId,passkey);
    Serial.println("p: pairing info, r: ignore next ACK, s: pause/resume new packets, d: disconnect");
}

void transmit(Packet packet){
    const uint64_t n=packet.seq;
    char json[256];
    int len=snprintf(json,sizeof(json),
        "{\"v\":1,\"source\":\"test\",\"id\":\"%016llx\",\"ts\":%lu,\"quality\":0.95,"
        "\"hr\":%u,\"spo2\":%s,\"hrv\":%u,\"skin\":34.2,\"movement\":%u,\"breathing\":14,\"snoring\":0}",
        n,(unsigned long)packet.ts,unsigned(60+n%20),n%7?"98":"null",unsigned(40+n%15),unsigned(n%2));
    if(len<=0 || size_t(len)>=sizeof(json))abort();
    if(!attempts)sent++;
    Serial.printf("TEST %s id=%016llx sent=%u acked=%u backlog=%u\n",attempts?"RETRY":"TX",n,sent,acked,unsigned(count));
    for(int offset=0;offset<len && subscribed && secureLink;offset+=19){
        uint8_t frame[20];
        int bytes=min(19,len-offset);
        frame[0]=(offset/19) | (offset+bytes==len?0x80:0);
        memcpy(frame+1,json+offset,bytes);
        dataChar->setValue(frame,bytes+1);
        dataChar->notify();
        delay(35);
    }
    retryDue=millis()+min(30000u,5000u << min(attempts,3u));
    ++attempts;
}

void loop(){
    uint32_t now=millis();
    if(Serial.available()){
        switch(Serial.read()){
          case 'p': Serial.printf("TEST %s code %06u sent=%u acked=%u\n",serialId,passkey,sent,acked);break;
          case 'r': skipAck=true;break;
          case 's': paused=!paused;Serial.printf("Paused=%d\n",paused);break;
          case 'd': for(auto peer:NimBLEDevice::getServer()->getPeerDevices())NimBLEDevice::getServer()->disconnect(peer);break;
        }
    }
    Command cmd;
    while(xQueueReceive(commands,&cmd,0)){
        if(cmd.clock){
            auto utc=strtoull(cmd.text,nullptr,10);
            if(utc>=1577836800 && utc<=2147483647){
                if(!baseUtc)sampleDue=now;
                baseUtc=utc;baseMillis=now;
                Serial.printf("TEST UTC set %lu\n",(unsigned long)baseUtc);
            }
        }else if(count && attempts && strtoull(cmd.text,nullptr,16)==backlog[head].seq){
            if(skipAck){skipAck=false;Serial.println("TEST deliberately ignoring ACK");continue;}
            Serial.printf("TEST ACK %s\n",cmd.text);
            head=(head+1)%CAP; --count; ++acked; attempts=0;
        }
    }
    if(baseUtc && !paused && int32_t(now-sampleDue)>=0){
        sampleDue=now+5000;
        if(count==CAP)Serial.println("TEST queue full, sample skipped");
        else{
            if(!prefs.putULong64("next",nextId+1))abort();
            backlog[(head+count)%CAP]={nextId++,baseUtc+(now-baseMillis)/1000};
            ++count;
        }
    }
    bool ready=secureLink && subscribed;
    if(ready && count && (!wasReady || !attempts || int32_t(now-retryDue)>=0))transmit(backlog[head]);
    wasReady=ready;
    delay(10);
}
