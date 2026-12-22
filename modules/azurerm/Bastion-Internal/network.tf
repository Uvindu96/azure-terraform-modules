# -------------------------------------------------------------------------------------
#
# Copyright (c) 2023, WSO2 LLC. (http://www.wso2.com). All Rights Reserved.
#
# This software is the property of WSO2 LLC. and its suppliers, if any.
# Dissemination of any information or reproduction of any material contained
# herein in any form is strictly forbidden, unless permitted by WSO2 expressly.
# You may not alter or remove any copyright or other notice from copies of this content.
#
# --------------------------------------------------------------------------------------

resource "azurerm_subnet" "bastion_subnet" {
  name                              = join("-", [var.subnet_abbreviation, var.subnet_name])
  resource_group_name               = var.resource_group_name
  virtual_network_name              = var.virtual_network_name
  address_prefixes                  = [var.subnet_address_prefix]
  service_endpoints                 = ["Microsoft.Sql", "Microsoft.ContainerRegistry", "Microsoft.Storage"]
  private_endpoint_network_policies = var.private_endpoint_network_policies
}

resource "azurerm_route_table" "bastion_route_table" {
  name                = join("-", [var.route_table_abbreviation, var.route_table_name])
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_route" "internet_route" {
  name                   = "ToInternet"
  resource_group_name    = var.resource_group_name
  route_table_name       = azurerm_route_table.bastion_route_table.name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = var.firewall_private_ip
  depends_on = [
    azurerm_route_table.bastion_route_table
  ]
}

resource "azurerm_subnet_route_table_association" "subnet_rt_association" {
  subnet_id      = azurerm_subnet.bastion_subnet.id
  route_table_id = azurerm_route_table.bastion_route_table.id
  depends_on = [
    azurerm_subnet.bastion_subnet,
    azurerm_route_table.bastion_route_table
  ]
}

# Create Network Security Group and rule
resource "azurerm_network_security_group" "bastion_nsg" {
  name                = join("-", [var.nsg_abbreviation, var.network_security_group_name])
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

# Optional public IP for SSH from an allowlist (operator breakout). Null when
# public_ip_enabled = false (default); production should rely on VPN / Azure
# Bastion rather than a public IP.
resource "azurerm_public_ip" "bastion_public_ip" {
  count               = var.public_ip_enabled ? 1 : 0
  name                = join("-", [var.public_ip_abbreviation, var.nic_name])
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
  allocation_method   = "Static"
  sku                 = "Standard"
}

# Create network interface
resource "azurerm_network_interface" "bastion_nic" {
  name                = join("-", [var.nic_abbreviation, var.nic_name])
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
  depends_on = [
    azurerm_subnet.bastion_subnet
  ]

  ip_configuration {
    name                          = join("-", [var.ip_configuration_abbreviation, var.ip_configuration_name])
    subnet_id                     = azurerm_subnet.bastion_subnet.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = var.public_ip_enabled ? azurerm_public_ip.bastion_public_ip[0].id : null
  }
}

# SSH allowlist on the bastion subnet NSG. Empty list = no public SSH rule
# (default); operators then rely on VPN / peering to reach the private IP.
resource "azurerm_network_security_rule" "bastion_ssh_allowlist" {
  count                       = length(var.ssh_source_ip_rules) == 0 ? 0 : 1
  name                        = "allow-ssh-from-allowlist"
  resource_group_name         = var.resource_group_name
  network_security_group_name = azurerm_network_security_group.bastion_nsg.name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "22"
  source_address_prefixes     = var.ssh_source_ip_rules
  destination_address_prefix  = "*"
  depends_on                  = [azurerm_network_security_group.bastion_nsg]
}

# Connect the security group to the subnet
resource "azurerm_subnet_network_security_group_association" "bastion_sec_association" {
  subnet_id                 = azurerm_subnet.bastion_subnet.id
  network_security_group_id = azurerm_network_security_group.bastion_nsg.id
  depends_on = [
    azurerm_subnet.bastion_subnet,
    azurerm_network_security_group.bastion_nsg
  ]
}

resource "azurerm_application_security_group" "bastion_application_security_group" {
  name                = join("-", [var.asg_abbreviation, var.application_security_group_name])
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_network_interface_application_security_group_association" "bastion_asg_association" {
  network_interface_id          = azurerm_network_interface.bastion_nic.id
  application_security_group_id = azurerm_application_security_group.bastion_application_security_group.id
  depends_on = [
    azurerm_network_interface.bastion_nic,
    azurerm_application_security_group.bastion_application_security_group
  ]
}
