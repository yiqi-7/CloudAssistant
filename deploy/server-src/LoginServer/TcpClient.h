#include <sys/sysinfo.h>
#include <string>
#include "define.h"

class TcpClient
{
public:
	TcpClient();
	void Create();
	bool Connect(std::string ip, uint16_t port);
	void Close();
	~TcpClient();
    void getMonitorInfo();
    bool Reconnect();  
protected:
    void get_mem_usage();
	void Send(uint8_t* data, uint32_t size);
private:
	FILE* file_;
	bool isConnect_;
	int sockfd_;
	std::string server_ip_;
	uint16_t server_port_ = 0;
	struct sysinfo info_;
	Monitor_body Monitor_info_;
};