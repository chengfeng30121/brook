#!/usr/bin/env bash
PATH=/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin:~/bin
export PATH

#=================================================
#   System Required: CentOS/Debian/Ubuntu
#   Description: Brook Port Forwarding Manager
#   Version: 1.1.1
#   Author: chengfeng3012, Toyo, yulewang, monret
#=================================================

sh_ver="1.1.1"
filepath=$(cd "$(dirname "$0")"; pwd)
file_1="${filepath}"
file="/usr/local/brook-pf"
brook_file="/usr/local/brook-pf/brook"
brook_conf="/usr/local/brook-pf/brook.conf"
brook_log="/usr/local/brook-pf/brook.log"
Crontab_file="/usr/bin/crontab"

github_base_url="https://gh-proxy.com/https://github.com"
api_base_url="https://api.github.com"
usercontent_base_url="https://gh-proxy.com/https://raw.githubusercontent.com"

Green_font_prefix="\033[32m" 
Red_font_prefix="\033[31m" 
Green_background_prefix="\033[42;37m" 
Red_background_prefix="\033[41;37m" 
Font_color_suffix="\033[0m"
Info="${Green_font_prefix}[信息]${Font_color_suffix}"
Error="${Red_font_prefix}[错误]${Font_color_suffix}"
Tip="${Green_font_prefix}[注意]${Font_color_suffix}"

check_root() {
    [[ $EUID -ne 0 ]] && echo -e "${Error} 当前非ROOT账号(或没有ROOT权限)，请使用 ${Green_background_prefix}sudo su${Font_color_suffix} 获取权限" && exit 1
}

check_sys() {
    if [[ -f /etc/redhat-release ]]; then
        release="centos"
    elif grep -q -E -i "debian" /etc/issue || grep -q -E -i "debian" /proc/version; then
        release="debian"
    elif grep -q -E -i "ubuntu" /etc/issue || grep -q -E -i "ubuntu" /proc/version; then
        release="ubuntu"
    elif grep -q -E -i "centos|red hat|redhat" /etc/issue || grep -q -E -i "centos|red hat|redhat" /proc/version; then
        release="centos"
    else
        echo -e "${Error} 不支持的操作系统!" && exit 1
    fi
    bit=$(uname -m)
}

Install_Tools() {
    echo "正在安装依赖...."
    if [[ ${release} == "centos" ]]; then
        yum install bind-utils -y > /dev/null 2>&1
    else
        apt-get install dnsutils -y > /dev/null 2>&1
    fi
    [[ $? -eq 0 ]] && echo "安装完成" || echo -e "${Error} 依赖安装失败!"
}

check_installed_status() {
    [[ ! -e ${brook_file} ]] && echo -e "${Error} Brook 未安装!" && exit 1
}

check_crontab_installed_status() {
    if [[ ! -e ${Crontab_file} ]]; then
        echo -e "${Tip} 安装Crontab..."
        if [[ ${release} == "centos" ]]; then
            yum install cronie -y
        else
            apt-get install cron -y
        fi
        [[ $? -ne 0 ]] && echo -e "${Error} Crontab安装失败!" && exit 1
    fi
}

check_pid() {
    PID=$(pgrep -f "brook relays")
}

check_new_ver() {
    echo -e "输入要安装的Brook版本 ${Green_font_prefix}[格式: v20200101]${Font_color_suffix}"
    echo -e "版本列表: ${Green_font_prefix}${github_base_url}/txthinking/brook/releases${Font_color_suffix}"
    read -e -p "(回车自动获取最新版):" brook_new_ver
    
    if [[ -z ${brook_new_ver} ]]; then
        brook_new_ver=$(curl -s ${api_base_url}/repos/txthinking/brook/releases/latest | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
        [[ -z ${brook_new_ver} ]] && echo -e "${Error} 获取最新版本失败!" && exit 1
        echo -e "${Info} 使用最新版: ${brook_new_ver}"
    fi
}

check_domain_ip_change() {
    Modify_success="0"
    user_all=$(grep -v '^[[:space:]]*$' ${brook_conf})
    user_num=$(echo "${user_all}" | wc -l)
    
    for((integer = 1; integer <= ${user_num}; integer++))
    do
        line=$(echo "${user_all}" | sed -n "${integer}p")
        user_port=$(echo ${line} | awk '{print $1}')
        user_ip_pf=$(echo ${line} | awk '{print $2}')
        user_port_pf=$(echo ${line} | awk '{print $3}')
        user_Enabled_pf=$(echo ${line} | awk '{print $4}')
        user_domain_pf=$(echo ${line} | awk '{print $5}')
        
        if [[ -n "${user_domain_pf}" ]]; then
            ip=$(dig +short ${user_domain_pf} | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
            if [[ -z "${ip}" ]]; then
                echo -e "${Error} [$(date "+%Y-%m-%d %H:%M:%S %u %Z")] 域名解析失败: ${user_domain_pf}" | tee -a ${brook_log}
                continue
            fi

            if [[ "${user_ip_pf}" != "${ip}" ]]; then
                echo -e "${Info} [$(date "+%Y-%m-%d %H:%M:%S %u %Z")] ${user_domain_pf} IP变更: ${user_ip_pf} -> ${ip}" | tee -a ${brook_log}
                sed -i "s/${user_port} ${user_ip_pf}/${user_port} ${ip}/" ${brook_conf}
                Modify_success="1"
            fi
        fi
    done
    
    [[ ${Modify_success} = "1" ]] && Restart_brook
}

Download_brook() {
    mkdir -p "${file}" || return 1
    cd "${file}" || return 1

    case "${bit}" in
        "x86_64") arch="amd64" ;;
        "aarch64") arch="arm64" ;;
        "armv7l") arch="arm7" ;;
        *) arch="386" ;;
    esac

    brook_url="${github_base_url}/txthinking/brook/releases/download/${brook_new_ver}/brook_linux_${arch}"
    
    if ! wget --no-check-certificate -N -O brook ${brook_url}; then
        echo -e "${Error} 下载失败! 版本: ${brook_new_ver} 架构: ${bit}"
        return 1
    fi
    
    chmod +x brook
}

Service_brook() {
    service_url="${usercontent_base_url}/chengfeng30121/brook/master/brook-pf_${release}"
    service_file="/etc/init.d/brook-pf"
    
    if ! wget --no-check-certificate -O ${service_file} ${service_url}; then
        echo -e "${Error} 服务脚本下载失败!"
        exit 1
    fi
    
    chmod +x ${service_file}
    
    if [[ ${release} == "centos" ]]; then
        chkconfig --add brook-pf
        chkconfig brook-pf on
    else
        update-rc.d -f brook-pf defaults
    fi
    
    echo -e "${Info} 服务脚本安装完成!"
}

Installation_dependency() {
    ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
}

read_config() {
    [[ ! -e ${brook_conf} ]] && echo -e "${Error} 配置文件不存在!" && exit 1
    user_all=$(grep -v '^[[:space:]]*$' ${brook_conf})
    user_all_num=$(echo "${user_all}" | wc -l)
    [[ -z ${user_all} ]] && echo -e "${Error} 配置为空!" && exit 1
}

Set_pf_Enabled() {
    read -e -p "是否启用该转发? [Y/n] (默认: Y):" pf_Enabled_un
    [[ -z ${pf_Enabled_un} ]] && pf_Enabled_un="y"
    [[ ${pf_Enabled_un} == [Yy] ]] && bk_Enabled="1" || bk_Enabled="0"
}

Set_port() {
    while true; do
        read -e -p "请输入本地监听端口 [1-65535]: " bk_port
        [[ -z "${bk_port}" ]] && echo "已取消!" && exit 1
        
        if [[ ${bk_port} =~ ^[1-9][0-9]{0,4}$ ]] && ((bk_port >= 1 && bk_port <= 65535)); then
            if check_port "${bk_port}"; then
                echo -e "${Error} 端口 ${bk_port} 已被占用!"
            else
                break
            fi
        else
            echo "请输入有效端口号!"
        fi
    done
}

Set_IP_pf() {
    read -e -p "请输入目标IP: " bk_ip_pf
    [[ -z "${bk_ip_pf}" ]] && echo "已取消!" && exit 1
}

Set_DOMAIN_pf() {
    read -e -p "请输入目标域名: " bk_domain_pf
    [[ -z "${bk_domain_pf}" ]] && echo "已取消!" && exit 1
}

Set_port_pf() {
    while true; do
        read -e -p "请输入目标端口 [1-65535]: " bk_port_pf
        [[ -z "${bk_port_pf}" ]] && echo "已取消!" && exit 1
        
        if [[ ${bk_port_pf} =~ ^[1-9][0-9]{0,4}$ ]] && ((bk_port_pf >= 1 && bk_port_pf <= 65535)); then
            break
        else
            echo "请输入有效端口号!"
        fi
    done
}

Set_port_Modify() {
    while true; do
        read -e -p "输入要修改的本地端口: " bk_port_Modify
        [[ -z "${bk_port_Modify}" ]] && echo "已取消!" && exit 1
        
        if check_port "${bk_port_Modify}"; then
            break
        else
            echo -e "${Error} 端口不存在: ${bk_port_Modify}"
        fi
    done
}

Set_brook() {
    check_installed_status
    echo && echo -e "请选择操作:
 ${Green_font_prefix}0.${Font_color_suffix} 添加域名转发
 ${Green_font_prefix}1.${Font_color_suffix} 添加IP转发
 ${Green_font_prefix}2.${Font_color_suffix} 删除转发
 ${Green_font_prefix}3.${Font_color_suffix} 修改转发
 ${Green_font_prefix}4.${Font_color_suffix} 启用/禁用转发
"
    read -e -p "(默认: 取消):" bk_modify
    case "${bk_modify}" in
        0) Add_pf_with_domain ;;
        1) Add_pf ;;
        2) Del_pf ;;
        3) Modify_pf ;;
        4) Modify_Enabled_pf ;;
        *) echo "已取消!" && exit 0 ;;
    esac
}

check_port() {
    grep -q "^$1 " ${brook_conf}
}

list_port() {
    user_all=$(grep -v '^[[:space:]]*$' ${brook_conf})
    [[ -z "${user_all}" ]] && echo -e "${Info} 无转发配置" && return
    
    user_num=$(echo "${user_all}" | wc -l)
    user_list_all=""
    
    while IFS= read -r line; do
        user_port=$(echo ${line} | awk '{print $1}')
        user_ip_pf=$(echo ${line} | awk '{print $2}')
        user_port_pf=$(echo ${line} | awk '{print $3}')
        user_Enabled_pf=$(echo ${line} | awk '{print $4}')
        user_domain_pf=$(echo ${line} | awk '{print $5}')
        
        if [[ ${user_Enabled_pf} == "0" ]]; then
            status="${Red_font_prefix}禁用${Font_color_suffix}"
        else
            status="${Green_font_prefix}启用${Font_color_suffix}"
        fi
        
        [[ -n "${user_domain_pf}" ]] && target="${user_domain_pf}" || target="${user_ip_pf}"
        user_list_all+="本地端口: ${Green_font_prefix}${user_port}${Font_color_suffix}\t 目标: ${Green_font_prefix}${target}:${user_port_pf}${Font_color_suffix}\t 状态: ${status}\n"
    done <<< "${user_all}"
    
    ip=$(curl -s ipinfo.io/ip || curl -s api.ip.sb/ip || echo "未知IP")
    echo -e "转发总数: ${Green_background_prefix}${user_num}${Font_color_suffix} 服务器IP: ${Green_background_prefix}${ip}${Font_color_suffix}"
    echo -e "${user_list_all}"
}

Add_pf_with_domain() {
    while true; do
        list_port
        Set_port
        Set_DOMAIN_pf
        Set_port_pf
        Set_pf_Enabled
        
        ip=$(dig +short ${bk_domain_pf} | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
        if [[ -z "${ip}" ]]; then
            echo -e "${Error} 域名解析失败: ${bk_domain_pf}"
            return 1
        fi
        
        echo "${bk_port} ${ip} ${bk_port_pf} ${bk_Enabled} ${bk_domain_pf}" >> ${brook_conf}
        echo -e "${Info} 添加成功: ${Green_font_prefix}${bk_port} -> ${bk_domain_pf}:${bk_port_pf}${Font_color_suffix}"
        
        read -e -p "继续添加? [Y/n]: " addyn
        [[ ${addyn} == [Nn] ]] && Restart_brook && break
    done
}

Add_pf() {
    while true; do
        list_port
        Set_port
        Set_IP_pf
        Set_port_pf
        Set_pf_Enabled
        
        echo "${bk_port} ${bk_ip_pf} ${bk_port_pf} ${bk_Enabled}" >> ${brook_conf}
        echo -e "${Info} 添加成功: ${Green_font_prefix}${bk_port} -> ${bk_ip_pf}:${bk_port_pf}${Font_color_suffix}"
        
        read -e -p "继续添加? [Y/n]: " addyn
        [[ ${addyn} == [Nn] ]] && Restart_brook && break
    done
}

Del_pf() {
    while true; do
        list_port
        Set_port_Modify
        
        if sed -i "/^${bk_port_Modify} /d" ${brook_conf}; then
            echo -e "${Info} 删除成功: ${Green_font_prefix}${bk_port_Modify}${Font_color_suffix}"
            
            if [[ $(wc -l < ${brook_conf}) -eq 0 ]]; then
                check_pid
                [[ -n ${PID} ]] && Stop_brook
                break
            fi
            
            read -e -p "继续删除? [Y/n]: " delyn
            [[ ${delyn} == [Nn] ]] && Restart_brook && break
        else
            echo -e "${Error} 删除失败!"
            break
        fi
    done
}

Modify_pf() {
    list_port
    Set_port_Modify
    echo -e "\n${Info} 设置新参数:"
    Set_port
    Set_IP_pf
    Set_port_pf
    Set_pf_Enabled
    
    sed -i "/^${bk_port_Modify} /d" ${brook_conf}
    echo "${bk_port} ${bk_ip_pf} ${bk_port_pf} ${bk_Enabled}" >> ${brook_conf}
    
    if grep -q "^${bk_port} ${bk_ip_pf} ${bk_port_pf} ${bk_Enabled}" ${brook_conf}; then
        Restart_brook
        echo -e "${Info} 修改成功: ${Green_font_prefix}${bk_port} -> ${bk_ip_pf}:${bk_port_pf}${Font_color_suffix}"
    else
        echo -e "${Error} 修改失败!"
    fi
}

Modify_Enabled_pf() {
    list_port
    Set_port_Modify
    
    line=$(grep "^${bk_port_Modify} " ${brook_conf})
    [[ -z "${line}" ]] && echo -e "${Error} 配置不存在!" && exit 1
    
    user_port=$(echo ${line} | awk '{print $1}')
    user_ip_pf=$(echo ${line} | awk '{print $2}')
    user_port_pf=$(echo ${line} | awk '{print $3}')
    user_Enabled_pf=$(echo ${line} | awk '{print $4}')
    
    if [[ ${user_Enabled_pf} == "0" ]]; then
        read -e -p "是否启用该转发? [Y/n] (默认: Y):" choice
        [[ -z ${choice} ]] && choice="y"
        new_status="1"
        action="启用"
    else
        read -e -p "是否禁用该转发? [Y/n] (默认: Y):" choice
        [[ -z ${choice} ]] && choice="y"
        new_status="0"
        action="禁用"
    fi
    
    if [[ ${choice} == [Yy] ]]; then
        sed -i "s/^${user_port} ${user_ip_pf} ${user_port_pf} ${user_Enabled_pf}/& ${user_domain_pf}/" ${brook_conf}
        sed -i "s/^${user_port} ${user_ip_pf} ${user_port_pf} ${user_Enabled_pf}/${user_port} ${user_ip_pf} ${user_port_pf} ${new_status}/" ${brook_conf}
        Restart_brook
        echo -e "${Info} ${action}成功: ${Green_font_prefix}${user_port}${Font_color_suffix}"
    else
        echo "操作取消!"
    fi
}

Install_brook() {
    check_root
    [[ -e ${brook_file} ]] && echo -e "${Error} Brook已安装!" && exit 1
    
    echo -e "${Info} 安装依赖..."
    Installation_dependency
    Install_Tools
    
    echo -e "${Info} 获取最新版本..."
    check_new_ver
    
    echo -e "${Info} 下载安装..."
    Download_brook || exit 1
    
    echo -e "${Info} 安装服务..."
    Service_brook
    
    echo -e "${Info} 初始化配置..."
    :> ${brook_conf}
    
    echo -e "${Info} 配置防火墙..."
    Set_iptables
    
    echo -e "${Info} Brook安装完成! 使用选项6添加转发规则"
}

Start_brook() {
    check_installed_status
    check_pid
    [[ -n ${PID} ]] && echo -e "${Error} Brook已在运行!" && exit 1
    /etc/init.d/brook-pf start
}

Stop_brook() {
    check_installed_status
    check_pid
    [[ -z ${PID} ]] && echo -e "${Error} Brook未运行!" && exit 1
    /etc/init.d/brook-pf stop
}

Restart_brook() {
    check_installed_status
    /etc/init.d/brook-pf restart
}

Uninstall_brook() {
    check_installed_status
    read -e -p "确定卸载Brook? [y/N]: " unyn
    [[ -z ${unyn} ]] && unyn="n"
    
    if [[ ${unyn} == [Yy] ]]; then
        check_pid
        [[ -n ${PID} ]] && kill -9 ${PID}
        
        crontab -l | grep -v "brook-pf-mod.sh monitor" | crontab -
        rm -rf ${file}
        
        if [[ ${release} == "centos" ]]; then
            chkconfig --del brook-pf
        else
            update-rc.d -f brook-pf remove
        fi
        
        rm -f /etc/init.d/brook-pf
        echo -e "${Info} Brook卸载完成!"
    else
        echo "卸载取消!"
    fi
}

View_Log() {
    [[ ! -e ${brook_log} ]] && echo -e "${Error} 日志文件不存在!" && exit 1
    echo -e "${Tip} 按 Ctrl+C 退出查看"
    tail -f ${brook_log}
}

Set_crontab_monitor_brook() {
    check_crontab_installed_status
    cron_status=$(crontab -l | grep -c "brook-pf-mod.sh monitor")
    
    if [[ ${cron_status} -eq 0 ]]; then
        echo -e "当前监控: ${Red_font_prefix}禁用${Font_color_suffix}"
        read -e -p "启用监控? [Y/n] (默认: Y):" choice
        [[ -z ${choice} ]] && choice="y"
        [[ ${choice} == [Yy] ]] && crontab_monitor_start
    else
        echo -e "当前监控: ${Green_font_prefix}启用${Font_color_suffix}"
        read -e -p "禁用监控? [y/N] (默认: N):" choice
        [[ -z ${choice} ]] && choice="n"
        [[ ${choice} == [Yy] ]] && crontab_monitor_stop
    fi
}

crontab_monitor_start() {
    crontab -l > /tmp/crontab.bak
    echo "*/1 * * * * /bin/bash ${file_1}/brook-pf-mod.sh monitor" >> /tmp/crontab.bak
    crontab /tmp/crontab.bak
    rm -f /tmp/crontab.bak
    [[ $(crontab -l | grep -c "brook-pf-mod.sh monitor") -gt 0 ]] && \
    echo -e "${Info} 监控已启用!" || \
    echo -e "${Error} 监控启用失败!"
}

crontab_monitor_stop() {
    crontab -l | grep -v "brook-pf-mod.sh monitor" | crontab -
    [[ $(crontab -l | grep -c "brook-pf-mod.sh monitor") -eq 0 ]] && \
    echo -e "${Info} 监控已禁用!" || \
    echo -e "${Error} 监控禁用失败!"
}

crontab_monitor_brook() {
    check_domain_ip_change
    check_installed_status
    check_pid
    
    if [[ -z ${PID} ]]; then
        echo -e "${Error} [$(date "+%Y-%m-%d %H:%M:%S")] Brook未运行，启动中..." | tee -a ${brook_log}
        Start_brook
        sleep 2
        check_pid
        [[ -n ${PID} ]] && \
        echo -e "${Info} [$(date "+%Y-%m-%d %H:%M:%S")] 启动成功!" | tee -a ${brook_log} || \
        echo -e "${Error} [$(date "+%Y-%m-%d %H:%M:%S")] 启动失败!" | tee -a ${brook_log}
    else
        echo -e "${Info} [$(date "+%Y-%m-%d %H:%M:%S")] Brook运行正常" | tee -a ${brook_log}
    fi
}

Set_iptables() {
    if [[ ${release} == "centos" ]]; then
        systemctl stop firewalld > /dev/null 2>&1
        systemctl disable firewalld > /dev/null 2>&1
        systemctl mask firewalld > /dev/null 2>&1
    fi
    
    iptables -P INPUT ACCEPT
    iptables -P FORWARD ACCEPT
    iptables -P OUTPUT ACCEPT
    iptables -F
    iptables -X
    iptables -Z
    echo -e "${Info} iptables规则已放行"
}

main_menu() {
    echo -e "  Brook端口转发管理脚本 ${Red_font_prefix}[v${sh_ver}]${Font_color_suffix}
  
 ${Green_font_prefix} 1.${Font_color_suffix} 安装 Brook
 ${Green_font_prefix} 2.${Font_color_suffix} 卸载 Brook
————————————
 ${Green_font_prefix} 3.${Font_color_suffix} 启动 Brook
 ${Green_font_prefix} 4.${Font_color_suffix} 停止 Brook
 ${Green_font_prefix} 5.${Font_color_suffix} 重启 Brook
————————————
 ${Green_font_prefix} 6.${Font_color_suffix} 管理转发规则
 ${Green_font_prefix} 7.${Font_color_suffix} 查看转发规则
 ${Green_font_prefix} 8.${Font_color_suffix} 查看日志
 ${Green_font_prefix} 9.${Font_color_suffix} 设置监控(DDNS必需)
————————————
 ${Green_font_prefix}10.${Font_color_suffix} 安装DNS工具
 ${Green_font_prefix}11.${Font_color_suffix} 重装服务脚本
 ${Green_font_prefix}12.${Font_color_suffix} 放行防火墙
————————————"
    
    if [[ -e ${brook_file} ]]; then
        check_pid
        if [[ -n "${PID}" ]]; then
            status="${Green_font_prefix}已安装${Font_color_suffix} 并 ${Green_font_prefix}已启动${Font_color_suffix}"
        else
            status="${Green_font_prefix}已安装${Font_color_suffix} 但 ${Red_font_prefix}未启动${Font_color_suffix}"
        fi
    else
        status="${Red_font_prefix}未安装${Font_color_suffix}"
    fi
    echo -e " 当前状态: ${status}"
    echo
    read -e -p " 请输入数字 [0-12]:" num
    case "$num" in
        1) Install_brook ;;
        2) Uninstall_brook ;;
        3) Start_brook ;;
        4) Stop_brook ;;
        5) Restart_brook ;;
        6) Set_brook ;;
        7) list_port ;;
        8) View_Log ;;
        9) Set_crontab_monitor_brook ;;
        10) Install_Tools ;;
        11) Service_brook ;;
        12) Set_iptables ;;
        *) echo "请输入正确数字 [1-12]" ;;
    esac
}

check_sys
action=$1
if [[ "${action}" == "monitor" ]]; then
    crontab_monitor_brook
else
    main_menu
fi